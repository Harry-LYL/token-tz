import Cocoa
import SwiftUI

struct DashboardStatus {
    var config = Store.load()
    var application: String?
    var clock = systemTimeZoneIdentifier()
    var agent = false
    var readFailed = false
    var loaded = false
    var usage: UsageSnapshot?
    var hasUsageApp = false

    static func read(using engine: Engine) -> Self {
        var state = Self()
        engine.config = state.config
        do { state.application = try SessionTZ.live.read() }
        catch { state.readFailed = true }
        state.agent = state.config.installed && state.config.autoStart && engine.agentRunning()
        state.hasUsageApp = UsageSnapshot.available
        if state.hasUsageApp { state.usage = UsageSnapshot.load() }
        state.loaded = true
        return state
    }

    var problem: String? {
        let cfg = config
        guard loaded, cfg.installed else { return nil }
        if readFailed { return "无法读取应用时区" }
        if cfg.autoStart && !agent { return "后台未运行" }
        if cfg.autoStart, let error = cfg.lastDaemonError { return error }
        if clock != cfg.homeTZ { return "本地时钟与设置不符" }
        if let last = cfg.lastTZ, application != last { return "应用时区与出口不符" }
        if cfg.autoStart, let stamp = cfg.lastDaemonCheck,
           let last = ISO8601DateFormatter().date(from: stamp),
           Date().timeIntervalSince(last) > Double(cfg.interval) * 2 + 30 { return "后台同步超时" }
        return nil
    }

    var headline: String {
        if !loaded { return "正在检查" }
        if !config.installed { return "尚未启用" }
        if let problem { return problem }
        if config.autoStart && config.lastDaemonCheck == nil { return "等待后台同步" }
        if !config.autoStart { return "仅应用打开时同步" }
        return "同步正常"
    }

    var lastSuccess: String {
        let stamp = config.autoStart ? config.lastDaemonCheck : config.lastCheck
        guard let str = stamp, let date = ISO8601DateFormatter().date(from: str) else { return "暂无成功记录" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = TimeZone(identifier: clock)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = fmt.timeZone
        fmt.dateFormat = calendar.isDateInToday(date) ? "HH:mm:ss" : "M月d日 HH:mm"
        return fmt.string(from: date)
    }
}

enum DashboardPage { case overview, settings, history }

struct Feedback: Equatable {
    let message: String
    var error = false
    let id = UUID()
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    @Published var status = DashboardStatus()
    @Published var page: DashboardPage = .overview
    @Published var busy: String?
    @Published var feedback: Feedback?
    @Published var records: [SyncRecord] = []
    @Published var visible = false

    private var window: NSWindow!
    private var timer: Timer?
    private var refreshing = false
    private var nextServiceCheck = Date.distantPast
    // 同一进程的 Engine 只在这个队列上使用，避免预览、手动和定时操作互相覆盖。
    private let worker = DispatchQueue(label: "com.harry.tzsync.controller", qos: .userInitiated)

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        let w = NSWindow(contentRect: NSRect(origin:.zero, size: Dashboard.size),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "TZSync"
        w.titlebarAppearsTransparent = true
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.moveToActiveSpace]
        w.contentView = NSHostingView(rootView: Dashboard(model: self))
        w.center()
        window = w
        let hidden = CommandLine.arguments.contains("--no-window")
        if !hidden { presentController() }
        refresh(startup: true)
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self, (self.visible && !self.window.isMiniaturized) || Date() >= self.nextServiceCheck else { return }
            self.refresh()
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        if !hidden && !status.config.installed && !CommandLine.arguments.contains("--no-auto-prompt") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.visible, !self.status.config.installed,
                      self.page == .overview, self.busy == nil else { return }
                self.enable()
            }
        }
    }

    private func installMenus() {
        let bar = NSMenu()
        let app = NSMenu(title: "TZSync")
        let prefs = app.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ",")
        prefs.target = self
        app.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(.separator())
        app.addItem(withTitle: "退出控制窗口", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(); appItem.submenu = app; bar.addItem(appItem)
        let edit = NSMenu(title: "编辑")
        for (label, selector, key) in [("撤销","undo:","z"),("剪切","cut:","x"),("拷贝","copy:","c"),
                                       ("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle: label, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let editItem = NSMenuItem(); editItem.submenu = edit; bar.addItem(editItem)
        NSApp.mainMenu = bar
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        presentController()
        refresh()
        return true
    }

    func windowWillClose(_ notification: Notification) {
        visible = false
        page = .overview
        feedback = nil
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if status.loaded { refresh() }
    }

    // Standard opens use the combined workspace. Option-open keeps maintenance available.
    private func presentController() {
        if !visible, status.config.installed, UsageSnapshot.integrated,
           !CommandLine.arguments.contains("--standalone"), !NSEvent.modifierFlags.contains(.option),
           NSWorkspace.shared.open(UsageSnapshot.appURL) { return }
        showWindow()
    }

    private func showWindow() {
        visible = true
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    @objc func settings() {
        guard busy == nil else { return }
        go(.settings)
    }

    func go(_ destination: DashboardPage) {
        page = destination
        feedback = nil
        if destination == .history { readHistory() }
    }

    func readHistory() {
        worker.async {
            let entries = SyncRecord.latest(logURL: Store.logURL)
            DispatchQueue.main.async { self.records = entries }
        }
    }

    func announce(_ result: Feedback) {
        feedback = result
        DispatchQueue.main.asyncAfter(deadline: .now() + (result.error ? 12 : 4)) { [weak self] in
            if self?.feedback?.id == result.id { self?.feedback = nil }
        }
    }

    func copy(_ text: String, message: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) { announce(Feedback(message: message)) }
        else { announce(Feedback(message: "复制失败", error: true)) }
    }

    private func refresh(startup: Bool = false) {
        guard !refreshing, busy == nil else { return }
        refreshing = true
        let serviceCheck = Date() >= nextServiceCheck
        let history = page == .history && visible
        if serviceCheck { nextServiceCheck = Date().addingTimeInterval(Double(status.config.interval)) }
        worker.async {
            let engine = Engine.shared
            var current = DashboardStatus.read(using: engine)
            let cfg = current.config
            if cfg.installed && cfg.autoStart {
                if serviceCheck && !current.agent {
                    let ok = engine.installAgent()
                    if ok { engine.removeLegacyAgent() }
                    Store.log(ok ? "后台同步已恢复" : "后台同步恢复失败")
                    if !ok && !engine.agentRunning() { _ = engine.syncOnce(notify: true) }
                    current = DashboardStatus.read(using: engine)
                }
                if startup && !engine.menuAgentRunning() && !engine.installMenuAgent(startNow: true) {
                    Store.log("菜单栏组件启动失败")
                }
            } else if cfg.installed && serviceCheck && !startup {
                _ = engine.syncOnce(notify: true)
                current = DashboardStatus.read(using: engine)
            }
            let entries = history ? SyncRecord.latest(logURL: Store.logURL) : nil
            let snapshot = current
            DispatchQueue.main.async {
                self.refreshing = false
                self.status = snapshot
                if let entries { self.records = entries }
            }
        }
    }

    private func perform(_ label: String, dismissOnSuccess: Bool = false, _ operation: @escaping (Engine) throws -> Feedback) {
        guard busy == nil else { return }
        busy = label
        feedback = nil
        worker.async {
            let engine = Engine.shared
            engine.reloadConfig()
            let result: Feedback
            do { result = try operation(engine) }
            catch {
                Store.log(error.localizedDescription)
                result = Feedback(message: error.localizedDescription, error: true)
            }
            let fresh = DashboardStatus.read(using: engine)
            DispatchQueue.main.async {
                self.busy = nil
                self.status = fresh
                if dismissOnSuccess && !result.error {
                    self.page = .overview
                    self.nextServiceCheck = Date().addingTimeInterval(Double(fresh.config.interval))
                }
                self.announce(result)
                if self.page == .history { self.readHistory() }
            }
        }
    }

    func synchronize() {
        if !status.config.installed { enable(); return }
        perform("正在同步") { engine in
            switch engine.syncOnce() {
            case .success(let d):
                return Feedback(message: "已核对应用时区 · \(d.tz)")
            case .failure(let failure):
                return Feedback(message: failure.localizedDescription, error: true)
            }
        }
    }

    private func enable() {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else {
            announce(Feedback(message: "请将 TZSync 拖到「应用程序」后再启用", error: true))
            return
        }
        perform("正在启用", dismissOnSuccess: true) { engine in
            engine.captureOriginals()
            guard engine.config.originalSystemTZ != nil else {
                return Feedback(message: "无法保存原始时区，未更改系统设置", error: true)
            }
            let (ok, detail) = engine.runPrivilegedSetup()
            guard ok else {
                Store.log("授权失败：\(detail)")
                return Feedback(message: detail, error: true)
            }
            let agent = engine.installAgent()
            if agent { engine.removeLegacyAgent() }
            engine.config = try Store.update { $0.installed = true; $0.autoStart = agent }
            if engine.config.notifications {
                DispatchQueue.main.async { Notifier.requestPermission() }
            }
            if agent {
                if !engine.menuAgentRunning() { _ = engine.installMenuAgent(startNow: true) }
                return Feedback(message: "已启用，正在检查出口时区")
            }
            _ = engine.syncOnce()
            return Feedback(message: "登录项启动失败，已切至应用内同步", error: true)
        }
    }

    func save(home: String, interval: Int, autoStart: Bool) {
        perform("正在保存", dismissOnSuccess: true) { engine in
            let result = engine.savePreferences(home: home, interval: interval, autoStart: autoStart,
                                                allowPreconfiguration: true)
            return Feedback(message: result.message, error: !result.ok)
        }
    }

    func uninstall() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "卸载并还原时区设置？"
        alert.informativeText = "将停止后台同步、移除登录项和系统助手，恢复启用前的应用时区、系统时区和自动时区开关。此操作需要管理员授权。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "卸载并还原").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { response in
            guard response == .alertSecondButtonReturn else { return }
            self.perform("正在还原", dismissOnSuccess: true) { engine in
                let (ok, detail) = engine.uninstall(restoreAutoTZ: true)
                return Feedback(message: ok ? "已卸载并还原" : detail, error: !ok)
            }
        }
    }
}
