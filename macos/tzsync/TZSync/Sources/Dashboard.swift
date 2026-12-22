import SwiftUI

// 命令行工具可直接使用属性包装器，无需加载 Xcode 的 State 宏。
private typealias LocalState<Value> = SwiftUI.State<Value>

private struct Panel: ViewModifier {
    @Environment(\.colorScheme) var scheme
    func body(content: Content) -> some View {
        content.background(Color.white.opacity(scheme == .dark ? 0.058 : 0.89),
                           in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.12 : 0.075)))
    }
}

private struct ActionLabel: View {
    let text: String
    let icon: String
    var busy = false
    var body: some View {
        HStack(spacing: 6) {
            if busy { ProgressView().controlSize(.small) }
            else { Image(systemName: icon) }
            Text(text)
        }.font(.system(size: 13, weight: .medium))
    }
}

private struct Message: View {
    let feedback: Feedback
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: feedback.error ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(feedback.error ? Color.orange : Color.green)
            Text(feedback.message).lineLimit(2).help(feedback.message)
        }.font(.system(size: 12, weight: .medium)).accessibilityElement(children: .combine)
    }
}

struct Dashboard: View {
    static let size = NSSize(width: 610, height: UsageSnapshot.available ? 542 : 462)
    @ObservedObject var model: AppDelegate
    @Environment(\.colorScheme) var scheme

    var body: some View {
        ZStack {
            if model.visible {
                switch model.page {
                case .overview: overview
                case .settings: SettingsView(model: model, config: model.status.config)
                case .history: HistoryView(model: model)
                }
            }
        }
        .padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 18)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(rgb: scheme == .dark ? 0x202124 : 0xf6f7fa))
        .tint(Color(rgb: scheme == .dark ? 0x409aff : 0x146de6))
    }

    private var overview: some View {
        let state = model.status
        let cfg = state.config
        let syncing = model.busy != nil
        let waiting = !state.loaded || !cfg.installed || (cfg.autoStart && cfg.lastDaemonCheck == nil)
        let warning = state.problem != nil
        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: warning ? "exclamationmark.triangle.fill" :
                        (waiting ? "clock" : "checkmark.circle.fill"))
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(warning ? Color.orange : (waiting ? Color.secondary : Color(rgb: 0x18a66b)))
                Text(state.headline).font(.system(size: 22, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8).help(state.headline)
                Spacer()
                Button(action: model.synchronize) {
                    ActionLabel(text: model.busy ?? (cfg.installed ? "立即同步" : "授权并启用"),
                                icon: cfg.installed ? "arrow.triangle.2.circlepath" : "lock.open", busy: syncing)
                        .padding(.horizontal, 5)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(syncing || !state.loaded).keyboardShortcut("r", modifiers: .command)
            }.frame(height: 38)
            Spacer(minLength: 12)
            HStack(spacing: 14) {
                ClockCard(application: true, identifier: state.application, expected: cfg.lastTZ, active: cfg.installed)
                ClockCard(application: false, identifier: state.clock, expected: cfg.homeTZ, active: cfg.installed)
            }
            Spacer(minLength: 12)
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    rowTitle("globe.asia.australia", "网络出口")
                    Spacer()
                    if let ip = cfg.lastIP, ip != "-" {
                        let city = cfg.lastCity == "-" ? nil : cfg.lastCity
                        Text([city, cfg.lastCountry].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        Text(ip).font(.system(size: 13, weight: .medium, design: .monospaced))
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled).layoutPriority(1)
                        Button { model.copy(ip, message: "已复制出口 IP") } label: {
                            Image(systemName: "doc.on.doc").frame(width: 19, height: 24)
                        }.buttonStyle(.borderless).help("复制出口 IP").accessibilityLabel("复制出口 IP")
                    } else { Text("等待探测").foregroundStyle(.secondary) }
                }.frame(height: 49).help("上次成功探测 · " + (cfg.lastSource ?? "暂无来源"))
                Divider()
                HStack(spacing: 9) {
                    rowTitle("arrow.triangle.2.circlepath", cfg.autoStart ? "后台同步" : "应用内同步")
                    Spacer()
                    if cfg.installed {
                        Text("每 \(cfg.interval) 秒").foregroundStyle(.secondary)
                        Text("·").foregroundStyle(.secondary)
                        Text("上次成功  \(state.lastSuccess)").monospacedDigit()
                    } else { Text("尚未启用").foregroundStyle(.secondary) }
                }.frame(height: 49)
            }
            .font(.system(size: 13)).padding(.horizontal, 16).modifier(Panel())
            if state.hasUsageApp {
                Spacer(minLength: 11)
                Button {
                    if !NSWorkspace.shared.open(UsageSnapshot.appURL) {
                        model.announce(Feedback(message: "未能打开 TokenMenu", error: true))
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chart.bar.fill").font(.system(size: 15))
                            .foregroundStyle(Color(rgb: 0xe17a36)).frame(width: 19)
                        Text("今日 Token").fontWeight(.medium)
                        if let usage = state.usage {
                            Text(UsageSnapshot.format(usage.today)).monospacedDigit()
                                .font(.system(size: 19, weight: .semibold, design: .rounded))
                            HStack(alignment: .bottom, spacing: 3) {
                                let maxValue = max(1, usage.days.map(\.tokens).max() ?? 1)
                                ForEach(usage.days) { day in
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(Color(rgb: 0xe17a36).opacity(day.id == usage.days.last?.id ? 1 : 0.54))
                                        .frame(width: 5, height: max(2, CGFloat(day.tokens) / CGFloat(maxValue) * 27))
                                }
                            }.help("近 14 天 · 上海时间")
                            Text(usage.status).font(.system(size: 11)).foregroundStyle(.secondary)
                                .lineLimit(1).help(usage.status)
                        }
                        Spacer(minLength: 2)
                        Text("用量与时区").foregroundStyle(Color.accentColor)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .font(.system(size: 13)).padding(.horizontal, 16).frame(height: 64)
                    .modifier(Panel()).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Spacer(minLength: 11)
            HStack(spacing: 14) {
                if let feedback = model.feedback { Message(feedback: feedback) }
                else {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                        Text(!cfg.installed ? "启用后，应用时区将跟随网络出口。" :
                            (warning ? "请查看同步记录，了解最近一次检查的详情。" : "时区变化后，重启已打开的应用即可生效。"))
                            .lineLimit(2)
                    }.font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { model.go(.history) } label: {
                    ActionLabel(text: "记录", icon: "clock.arrow.circlepath")
                }.keyboardShortcut("l", modifiers: .command)
                Button(action: model.settings) {
                    ActionLabel(text: "设置", icon: "gearshape")
                }.disabled(syncing).keyboardShortcut(",", modifiers: .command)
            }
            .buttonStyle(.borderless).frame(height: 34)
        }
    }

    private func rowTitle(_ icon: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary).frame(width: 19)
            Text(title).fontWeight(.medium)
        }.fixedSize()
    }
}

private struct DetailHeading<Actions: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        HStack(spacing: 10) {
            Button(action: back) {
                Image(systemName: "chevron.left").fontWeight(.semibold).frame(width: 15, height: 19)
            }.keyboardShortcut(.cancelAction).help("返回概览").accessibilityLabel("返回概览")
            Text(title).font(.system(size: 21, weight: .semibold))
            Spacer()
            actions()
        }.frame(height: 38)
    }
}

private struct SettingsView: View {
    @ObservedObject var model: AppDelegate
    @LocalState private var home: String
    @LocalState private var interval: String
    @LocalState private var autoStart: Bool
    @LocalState private var choosing = false

    init(model: AppDelegate, config: Config) {
        self.model = model
        _home = State(initialValue: config.homeTZ)
        _interval = State(initialValue: String(config.interval))
        _autoStart = State(initialValue: config.autoStart)
    }

    var body: some View {
        let cfg = model.status.config
        let zone = home.trimmingCharacters(in: .whitespacesAndNewlines)
        let seconds = Int(interval) ?? 0
        let error = TimeZone(identifier: zone) == nil ? "请选择有效的时区" :
                   (!(60...3600).contains(seconds) ? "检查间隔需在 60 到 3600 秒之间" : nil)
        let changed = home != cfg.homeTZ || seconds != cfg.interval || autoStart != cfg.autoStart
        VStack(spacing: 16) {
            DetailHeading(title: "设置", back: { model.go(.overview) }) {
                Text("TZSync " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                HStack {
                    description("本地时区", "用于菜单栏、锁屏和系统时钟")
                    Spacer()
                    TextField("Asia/Shanghai", text: $home)
                        .textFieldStyle(.roundedBorder).frame(width: 192)
                        .accessibilityLabel("本地时区")
                    Button("选择…") { choosing.toggle() }.popover(isPresented: $choosing) {
                        ZonePicker(selection: $home, presented: $choosing)
                    }
                }.frame(height: 77)
                Divider()
                HStack {
                    description("检查间隔", "可设为 60 到 3600 秒")
                    Spacer()
                    TextField("60", text: $interval).multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder).frame(width: 74).accessibilityLabel("检查间隔（秒）")
                    Text("秒")
                    Stepper("调整秒数", value: Binding(get: { seconds }, set: { interval = String($0) }),
                            in: 60...3600, step: 60).labelsHidden()
                }.frame(height: 77)
                Divider()
                HStack {
                    description("登录时自动启动", autoStart ? "关闭控制窗口后，后台和菜单栏继续运行" :
                                "关闭后台和菜单栏，仅在 TZSync 运行时同步")
                    Spacer()
                    Toggle("登录时自动启动", isOn: $autoStart).toggleStyle(.switch).labelsHidden()
                        .disabled(!cfg.installed)
                }.frame(height: 77)
            }.padding(.horizontal, 17).modifier(Panel()).controlSize(.large)
            HStack {
                if let error { Message(feedback: Feedback(message: error, error: true)) }
                else if let feedback = model.feedback { Message(feedback: feedback) }
                else { Text("应用时区由网络出口决定，不受本地时区设置影响。").foregroundStyle(.secondary) }
                Spacer()
            }.font(.system(size: 12)).frame(height: 34)
            Spacer(minLength: 0)
            HStack {
                if cfg.installed {
                    Button("卸载并还原…", role: .destructive, action: model.uninstall)
                        .buttonStyle(.borderless).foregroundStyle(Color.red)
                }
                Spacer()
                Button("取消") { model.go(.overview) }
                Button(model.busy ?? "保存设置") { model.save(home: zone, interval: seconds, autoStart: autoStart) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(error != nil || !changed)
            }.controlSize(.large)
        }.disabled(model.busy != nil)
    }

    private func description(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 14, weight: .medium))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

private struct HistoryView: View {
    @ObservedObject var model: AppDelegate
    @LocalState private var issuesOnly = false
    @LocalState private var query = ""
    var body: some View {
        let entries = model.records.filter { (!issuesOnly || $0.issue) &&
            (query.isEmpty || $0.line.localizedCaseInsensitiveContains(query)) }
        VStack(spacing: 14) {
            DetailHeading(title: "同步记录", back: { model.go(.overview) }) {
                Picker("筛选", selection: $issuesOnly) {
                    Text("全部").tag(false)
                    Text("仅异常").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 150)
            }
            HStack {
                TextField("搜索时区、IP 或消息", text: $query).textFieldStyle(.roundedBorder)
                Button(action: model.readHistory) { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("刷新记录").help("刷新记录").keyboardShortcut("r")
            }.controlSize(.large)
            if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: issuesOnly ? "checkmark.circle" : "doc.text.magnifyingglass")
                        .font(.system(size: 29))
                    Text(!query.isEmpty ? "没有匹配的记录" : (issuesOnly ? "最近的记录中没有异常" : "暂无同步记录"))
                }
                .foregroundStyle(.secondary).frame(maxWidth:.infinity, maxHeight:.infinity).modifier(Panel())
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(entries) { entry in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: entry.issue ? "exclamationmark.triangle.fill" : "circle.fill")
                                    .font(.system(size: entry.issue ? 12 : 7))
                                    .foregroundStyle(entry.issue ? Color.orange : Color.secondary.opacity(0.6))
                                    .frame(width: 14, height: 17)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.message).font(.system(size: 13)).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(entry.timestamp).monospacedDigit().font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }.padding(.vertical, 10)
                            Divider()
                        }
                    }.padding(.horizontal, 14)
                }.modifier(Panel()).clipShape(RoundedRectangle(cornerRadius: 14))
            }
            HStack {
                if let feedback = model.feedback { Message(feedback: feedback) }
                else { Text("显示 \(entries.count) 条 · 可筛选最近 200 条").font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer()
                Button("复制结果") { model.copy(entries.map(\.line).joined(separator: "\n"), message: "已复制 \(entries.count) 条记录") }
                    .disabled(entries.isEmpty)
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([Store.logURL]) }
            }.frame(height: 32)
        }
    }
}
