import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>
private let orange = Color(rgb: 0xde6b29)
private let success = Color(rgb: 0x18956e)

final class WorkspaceModel: ObservableObject {
    static let controller = URL(fileURLWithPath: "/Applications/TZSync.app")
    @Published var zones: Snapshot?
    @Published var usage: UsageSnapshot?
    @Published var selection: Selection?
    @Published var refreshing = false
    @Published var syncing = false
    @Published var notice: String?
    @Published var syncFailed = false
    @Published var active = false
    @Published var compactMode = false
    var openIsland: () -> Void = {}
    var closePanels: () -> Void = {}
    @Published var saving = false
    @Published var settingsOpen = false
    @Published var records: [SyncRecord] = []
    var busy: Bool { refreshing || syncing || usage?.refreshing == true }
    var collect: () -> Void = {}
    var onZones: ((Snapshot) -> Void)?
    private let worker = DispatchQueue(label: "local.token-menu.clocks", qos: .utility)
    private var reading = false
    private var reset: DispatchWorkItem?

    func readZones() {
        guard !reading && !syncing else { return }
        reading = true
        worker.async {
            let state = Snapshot.load()
            DispatchQueue.main.async {
                self.reading = false
                self.zones = state
                self.onZones?(state)
            }
        }
    }

    func display(_ text: String, error: Bool = false) {
        reset?.cancel()
        syncFailed = error
        notice = text
        let action = DispatchWorkItem { [weak self] in self?.notice = nil }
        reset = action
        DispatchQueue.main.asyncAfter(deadline: .now() + (error ? 18 : 5), execute: action)
    }

    func openController() {
        if !NSWorkspace.shared.open(Self.controller) { display("未找到 TZSync", error: true) }
    }

    func refreshAll() {
        if !refreshing && usage?.refreshing != true { collect() }
        synchronize()
    }

    func synchronize() {
        guard !syncing, !saving, zones?.enabled == true else { return }
        syncing = true
        notice = nil
        worker.async(qos: .userInitiated) { [weak self] in
            let error = Snapshot.synchronize(using: Self.controller)
            DispatchQueue.main.async {
                guard let self else { return }
                let hadWarning = self.zones?.warning == true
                self.syncing = false
                self.display(error ?? "时区同步成功", error: error != nil)
                self.readZones()
                if error == nil && hadWarning {
                    for delay in [1.2, 3.0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                            if self?.zones?.warning == true { self?.readZones() }
                        }
                    }
                }
            }
        }
    }
    func readHistory() {
        worker.async {
            let items = SyncRecord.latest()
            DispatchQueue.main.async { self.records = items }
        }
    }

    func save(_ home: String, _ seconds: Int, _ automatic: Bool) {
        guard !saving && !syncing else { return }
        saving = true
        let executable = Self.controller.appendingPathComponent("Contents/MacOS/TZSync").path
        worker.async(qos: .userInitiated) {
            let (code, text) = runZoneCommand(executable,
                ["--save-preferences", home, String(seconds), automatic ? "1" : "0"], timeout: 90)
            let result = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            let ok = code == 0 && result?["ok"] as? Bool == true
            let message = result?["message"] as? String ?? "无法保存，请检查 TZSync"
            DispatchQueue.main.async {
                self.saving = false
                self.display(message, error: !ok)
                self.settingsOpen = false
                self.readZones()
            }
        }
    }
}

// The illustrated status bar and the interactive chart share one window and one data refresh.
struct Workspace: View {
    @ObservedObject var model: WorkspaceModel
    @Environment(\.colorScheme) private var scheme
    private var u: UsageSnapshot? { model.usage }
    private var z: Snapshot? { model.zones }
    var body: some View {
        GeometryReader { proxy in
            let tight = proxy.size.width < 1060
            let width = proxy.size.width - 40
            if model.active {
                VStack(spacing: model.compactMode ? 0 : 10) {
                    controls(tight: tight).frame(height: 36)
                    if !model.compactMode {
                        HStack(spacing: 12) {
                            HStack(spacing: 12) {
                                MiniClock(app: true, identifier: z?.application, target: z?.expected, small: proxy.size.height < 218)
                                MiniClock(app: false, identifier: z?.clock, target: z?.home, small: proxy.size.height < 218)
                            }.frame(width: (width - 12) / 2)
                            totals(tight: tight)
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, model.compactMode ? 24 : 28)
                .padding(.bottom, model.compactMode ? 6 : 14)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .clipped()
                .foregroundStyle(scheme == .dark ? Color(rgb: 0xeef1f5) : Color(rgb: 0x182639))
                .animation(.spring(response: 0.34, dampingFraction: 0.88), value: model.compactMode)
            }
        }
        .background(scheme == .dark ? Color(rgb: 0x191c21) : Color(rgb: 0xf2f4f7))
        .ignoresSafeArea()
    }

    private func controls(tight: Bool) -> some View {
        let ip = z?.ip ?? "—"
        let warning = z?.warning == true || z?.enabled == false
        let ok = !warning && z?.automatic == true
        let status = ok ? "同步正常" : z?.state ?? "读取中"
        return HStack(spacing: tight ? 9 : 13) {
            if let image = NSImage(named: "AppIcon") {
                Image(nsImage: image).resizable().frame(width: 31, height: 31)
            }
            Text("用量与时区").font(.system(size: 18, weight: .semibold)).fixedSize()
            Divider().frame(height: 16)
            HStack(spacing: 5) {
                Image(systemName: warning ? "exclamationmark.triangle.fill" : ok ? "checkmark.circle.fill" : "clock")
                    .foregroundStyle(warning ? Color.orange : ok ? success : .secondary)
                Text(status).fontWeight(.medium)
            }.fixedSize().help(z?.summary ?? "")
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(ip, forType: .string)
                model.display("已复制出口 IP")
            } label: {
                HStack(spacing: 5) {
                    Text(ip).monospacedDigit().truncationMode(.middle)
                    Image(systemName: "doc.on.doc").font(.system(size: 10))
                }.foregroundStyle(.secondary)
            }.buttonStyle(.plain).disabled(z?.ip == nil).help("复制出口 IP  " + ip)
            Spacer(minLength: 0)
            if let message = model.notice {
                Text(message).foregroundStyle(model.syncFailed ? Color.orange : success).help(message)
            } else {
                if let z, z.enabled && z.automatic && !z.warning {
                    Text("时区 " + z.detail.suffix(8)).monospacedDigit().foregroundStyle(.secondary).help(z.summary)
                    Text("·").foregroundStyle(.secondary)
                }
                if let u {
                    Text(u.refreshing ? "用量采集中" : (u.failed || u.stale ? u.status : "用量 " + u.updated))
                        .monospacedDigit().foregroundStyle(u.failed || u.stale ? Color.orange : .secondary)
                        .help("用量每 5 分钟更新，按上海时间统计")
                }
            }
            Button(action: model.refreshAll) {
                HStack(spacing: 5) {
                    if model.busy { ProgressView().controlSize(.small).scaleEffect(0.85) }
                    else { Image(systemName: "arrow.clockwise").fontWeight(.semibold) }
                    Text(model.busy ? "刷新中" : "全部刷新").fontWeight(.semibold)
                }
                .frame(width: 96, height: 30).foregroundStyle(Color.white)
                .background(Color(rgb: 0xd86020).opacity(model.busy ? 0.76 : 1), in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).disabled(model.busy || model.saving)
                .keyboardShortcut("r").help("同时刷新用量并同步时区")
            Button {
                model.closePanels()
                model.settingsOpen.toggle()
            } label: {
                Image(systemName: "gearshape").font(.system(size: 16, weight: .medium))
                    .frame(width: 32, height: 30)
                    .background(.secondary.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).accessibilityLabel("设置").help("用量、时区、灵动岛与记录")
                .keyboardShortcut(",").popover(isPresented: $model.settingsOpen, arrowEdge: .bottom) {
                    Preferences(model: model)
                }
        }.font(.system(size: 12.5)).lineLimit(1)
    }
    private func measure(_ label: String, _ value: String, _ caption: String, _ size: CGFloat,
                         help: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit().minimumScaleFactor(0.55)
                .foregroundStyle(accent ? Color(rgb: scheme == .dark ? 0xffaf73 : 0xbf531b) : Color.primary)
            Text(caption).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                .minimumScaleFactor(0.76)
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .help(help).accessibilityElement(children: .combine)
    }
    private func totals(tight: Bool) -> some View {
        let font: CGFloat = tight ? 29 : 34
        let selection = model.selection
        let caption = selection?.comparison ?? "正在读取"
        let detail = selection.map { "\($0.from) 至 \($0.to)  ·  \($0.total.formatted()) tokens" } ?? ""
        return HStack(spacing: tight ? 20 : 30) {
            measure(selection?.title ?? "所选用量", selection.map { UsageSnapshot.format($0.total) } ?? "—",
                    caption, font, help: detail + "\n按上海自然日统计，比较时使用相同的模型筛选。", accent: true)
            Divider().frame(height: 65)
            measure(selection?.secondaryLabel ?? "日均用量", selection?.secondary.map(UsageSnapshot.format) ?? "—",
                    selection?.secondaryCaption ?? "—", font,
                    help: selection?.span == 1 ? "上一自然日同一组模型的用量" : "按选中区间的全部自然日计算，包含没有记录的天数。")
        }.padding(.horizontal, tight ? 22 : 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(scheme == .dark ? Color(rgb: 0x262a31) : .white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.primary.opacity(0.08)))
    }
}

private struct MiniClock: View {
    let app: Bool
    let identifier: String?
    let target: String?
    let small: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        TimelineView(.periodic(from: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)), by: 1)) { tick in
            let zone = identifier.flatMap(TimeZone.init(identifier:))
            var cal: Calendar {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = zone ?? .gmt
                return cal
            }
            let c = cal.dateComponents([.hour, .minute, .second, .day, .month], from: tick.date)
            let id = identifier ?? "—"
            let city = ZoneLabel.cities[id] ?? id.components(separatedBy: "/").last ?? id
            let night = zone != nil && !(6..<19).contains(c.hour ?? 12)
            let dim = night || scheme == .dark
            let ink = dim ? Color.white : Color(rgb: app ? 0x102f54 : 0x532e20)
            ZStack(alignment: .topLeading) {
                Skyline(city: id, cool: app, dim: dim, night: night).equatable()
                VStack(alignment: .leading, spacing: small ? 2 : 4) {
                    HStack(spacing: 5) {
                        Image(systemName: app ? "square.grid.2x2.fill" : "clock.fill")
                        Text((app ? "应用 · " : "本地 · ") + city).lineLimit(1)
                        Spacer()
                        if let zone { Text(ZoneLabel.offset(zone, tick.date)).font(.system(size: 11)) }
                    }.font(.system(size: 12, weight: .semibold))
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(zone == nil ? "––:––" : String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0))
                            .font(.system(size: small ? 27 : 32, weight: .semibold, design: .rounded))
                        if zone != nil {
                            Text(String(format: ":%02d", c.second ?? 0)).font(.system(size: 16, weight: .medium, design: .rounded)).opacity(0.74)
                        }
                    }.monospacedDigit()
                    if let target, id != target {
                        Text("应为 " + target).font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: 135, alignment: .leading).lineLimit(1).minimumScaleFactor(0.76)
                    } else if zone != nil {
                        Text("\(c.month ?? 1) 月 \(c.day ?? 1) 日").font(.system(size: 11.5)).opacity(0.8)
                    }
                }.foregroundStyle(ink).padding(.horizontal, 16).padding(.top, small ? 9 : 12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(ink.opacity(0.07)))
            .help(id)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityElement(children: .combine)
    }
}

private struct Preferences: View {
    @ObservedObject var model: WorkspaceModel
    @LocalState private var home: String
    @LocalState private var seconds: String
    @LocalState private var automatic: Bool
    @LocalState private var history = false
    @LocalState private var issues = false
    @LocalState private var query = ""
    @LocalState private var choosing = false
    init(model: WorkspaceModel) {
        self.model = model
        _home = State(initialValue: model.zones?.home ?? "")
        _seconds = State(initialValue: String(model.zones?.seconds ?? 60))
        _automatic = State(initialValue: model.zones?.automatic ?? false)
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                if history {
                    Button { history = false } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("返回设置")
                }
                Text(history ? "同步记录" : "设置").font(.system(size: 17, weight: .semibold))
                Spacer()
                if history {
                    Toggle("仅异常", isOn: $issues)
                    Button(action: model.readHistory) { Image(systemName: "arrow.clockwise") }
                }
                Button("完成") { model.settingsOpen = false }.disabled(model.saving)
            }
            if history { log } else { controls }
        }.padding(19).frame(width: 434)
    }
    private var controls: some View {
        let id = home.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = Int(seconds) ?? 0
        let valid = TimeZone(identifier: id) != nil && (60...3600).contains(value)
        let changed = id != model.zones?.home || value != model.zones?.seconds || automatic != model.zones?.automatic
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("Token 用量", systemImage: "chart.bar")
                Spacer()
                Text("上海时间 · 每 5 分钟").foregroundStyle(.secondary)
                Button("刷新用量", action: model.collect).disabled(model.refreshing || model.usage?.refreshing == true)
            }
            HStack {
                Label("灵动岛", systemImage: "capsule")
                Spacer()
                Text("全屏时按住 ⌥ 移入").foregroundStyle(.secondary)
                    .help("按住 Option 移到刘海中央，点击出现的胶囊。浏览器贴顶时也适用。")
                Button("调整位置与大小…") {
                    model.settingsOpen = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.openIsland() }
                }
            }
            Divider()
            HStack {
                Label("应用时区", systemImage: "globe.asia.australia")
                Spacer()
                Text(model.zones?.application ?? "—").foregroundStyle(.secondary)
                Button("同步时区", action: model.synchronize).disabled(model.syncing || model.zones?.enabled != true)
            }
            HStack {
                Label("本地时钟", systemImage: "clock")
                Spacer()
                TextField("Asia/Shanghai", text: $home).frame(width: 171).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("本地时区")
                Button("选择…") { choosing = true }.popover(isPresented: $choosing) {
                    ZonePicker(selection: $home, presented: $choosing)
                }
            }
            HStack {
                Label("检查间隔", systemImage: "timer")
                Spacer()
                TextField("60", text: $seconds).multilineTextAlignment(.trailing).frame(width: 70)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("检查间隔（秒）")
                Stepper("秒", value: Binding(get: { value }, set: { seconds = String($0) }),
                        in: 60...3600, step: 60)
            }
            Toggle("登录后自动同步时区", isOn: $automatic).toggleStyle(.switch).controlSize(.small)
            if !valid { Text("请选择有效的时区，检查间隔为 60 至 3600 秒。").foregroundStyle(Color.orange) }
            else {
                Text("本地时钟用于菜单栏与系统。应用时区变化后，重启已打开的应用即可生效。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("同步记录") { model.readHistory(); history = true }
                Spacer()
                if model.zones?.enabled == true {
                    Button(model.saving ? "正在保存…" : "保存设置") { model.save(id, value, automatic) }
                        .disabled(!valid || !changed || model.syncing).buttonStyle(.borderedProminent).tint(orange)
                } else {
                    Button("打开 TZSync", action: model.openController)
                }
            }
        }.disabled(model.saving)
    }
    private var log: some View {
        let records = model.records.filter {
            (!issues || $0.issue) && (query.isEmpty || $0.line.localizedCaseInsensitiveContains(query))
        }
        return VStack {
            TextField("搜索时区、IP 或消息", text: $query).textFieldStyle(.roundedBorder)
            if records.isEmpty {
                Text("没有匹配的记录").foregroundStyle(.secondary).frame(height: 286)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(records) { record in
                            Text(record.timestamp).font(.system(size: 11)).foregroundStyle(.secondary)
                            Text(record.message).font(.system(size: 12))
                                .foregroundStyle(record.issue ? Color.orange : .primary)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            Divider()
                        }
                    }.padding(.top, 6)
                }.frame(height: 286)
            }
        }
    }
}
