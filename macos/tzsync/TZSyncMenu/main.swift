import Cocoa
import SwiftUI

final class MenuDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private lazy var player = CompanionPlayer(statusItem.button)
    private var style = Companion(saved: UserDefaults.standard.string(forKey: Companion.preference))
    private let styles = NSMenu(title: "菜单栏样式")
    private let worker = DispatchQueue(label: "com.harry.tzsync.menu.status", qos: .utility)
    private let display = MenuState()
    private lazy var summary = NSHostingView(rootView: MenuSummary(state: display))
    private var ticker: Timer?
    private var lastPoll = Date.distantPast
    private let overview = NSMenuItem(title: "打开用量与时区", action: #selector(openOverview), keyEquivalent: "")
    private let controller = NSMenuItem(title: "打开时区控制台", action: #selector(openController), keyEquivalent: "")
    private let feedback = NSMenuItem()
    private let sync = NSMenuItem(title: "立即同步", action: #selector(syncNow), keyEquivalent: "r")
    private var timer: Timer?
    private var snapshot: Snapshot? { display.zones }
    private var refreshing = false
    private var syncing = false
    private var reset: DispatchWorkItem?
    private let appURL: URL = {
        let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return host.lastPathComponent == "TZSync.app" ? host : URL(fileURLWithPath: "/Applications/TZSync.app")
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let button = statusItem.button
        button?.title = "TZ"
        button?.imagePosition = .imageLeading
        button?.font = .systemFont(ofSize: 12, weight: .medium)
        button?.setAccessibilityLabel("TZSync")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        let header = NSMenuItem()
        summary.sizingOptions = []
        summary.frame = NSRect(x: 0, y: 0, width: 322, height: 137)
        header.view = summary
        menu.addItem(header)
        menu.addItem(.separator())
        overview.target = self
        overview.image = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: nil)
        overview.isHidden = !UsageSnapshot.available
        menu.addItem(overview)
        controller.target = self
        controller.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        controller.isHidden = UsageSnapshot.integrated
        menu.addItem(controller)
        sync.target = self
        sync.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(sync)
        feedback.isEnabled = false
        feedback.isHidden = true
        menu.addItem(feedback)
        menu.addItem(.separator())
        let appearance = NSMenuItem(title: styles.title, action: nil, keyEquivalent: "")
        appearance.image = NSImage(systemSymbolName: "face.smiling", accessibilityDescription: nil)
        styles.autoenablesItems = false
        for choice in Companion.allCases {
            if choice == Companion.cast.first || choice == .hamster || choice == .daylight { styles.addItem(.separator()) }
            let item = NSMenuItem(title: choice.title, action: #selector(selectStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == style ? .on : .off
            switch choice {
            case .parade:
                item.image = NSImage(systemSymbolName: "shuffle", accessibilityDescription: nil)
                item.toolTip = "每次出场表演两套动作，全员出场后重新打乱顺序。"
            case .daylight: item.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: nil)
            default:
                let pose: Companion.Pose = [.puppy, .panda, .bunny, .chick, .octopus, .owl, .otter].contains(choice) ? .perk : .cheer
                item.image = Companion.Frame(character: choice, pose: pose, night: false, gentle: true).image()
            }
            if choice == .cat { item.toolTip = "摆尾小憩、挥爪、叼鱼和拍毛线球" }
            styles.addItem(item)
        }
        appearance.submenu = styles
        menu.addItem(appearance)
        let quit = NSMenuItem(title: "退出状态栏入口", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        quit.toolTip = "后台自动同步继续运行"
        menu.addItem(quit)
        statusItem.menu = menu
        render()
        refresh()

        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func menuWillOpen(_ menu: NSMenu) {
        display.date = Date()
        display.tracking = true
        render()
        refresh()
        ticker?.invalidate()
        let next = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 1)
        let tick = Timer(fire: next, interval: 1, repeats: true) { [weak self] _ in
            guard let self, self.display.tracking else { return }
            let now = Date()
            self.display.date = now
            // Once a check is due, wait for the daemon to report a real result.
            if self.snapshot?.remaining(at: now) == 0 && now.timeIntervalSince(self.lastPoll) >= 3 {
                self.refresh()
            }
        }
        RunLoop.main.add(tick, forMode: .eventTracking)
        ticker = tick
    }

    func menuDidClose(_ menu: NSMenu) {
        ticker?.invalidate()
        ticker = nil
        display.tracking = false
    }

    private func refresh() {
        guard !refreshing, !syncing else { return }
        refreshing = true
        lastPoll = Date()
        worker.async {
            let current = Snapshot.load()
            let available = UsageSnapshot.available
            let usage = available ? UsageSnapshot.load() : nil
            DispatchQueue.main.async {
                self.refreshing = false
                self.display.zones = current
                self.display.date = Date()
                self.display.usage = usage
                self.summary.setFrameSize(NSSize(width: 322, height: usage == nil ? 137 : 194))
                self.controller.isHidden = UsageSnapshot.integrated && current.enabled
                self.overview.isHidden = !available
                self.overview.title = "打开用量与时区"
                self.overview.toolTip = usage?.status
                self.render()
            }
        }
    }

    private func render() {
        summary.toolTip = snapshot?.summary
        sync.isEnabled = !syncing && snapshot?.enabled == true
        sync.title = syncing ? "正在同步…" : "同步时区"
        let button = statusItem.button
        button?.title = snapshot?.shortCode ?? "TZ"
        let daylight = snapshot?.dayIcon(at: Date()) ?? "globe"
        let icon: NSImage?
        if !feedback.isHidden {
            icon = feedback.image
        } else if syncing || snapshot?.warning == true || snapshot == nil || style == .daylight {
            let symbol = syncing ? "arrow.triangle.2.circlepath" :
                (snapshot?.warning == true ? "exclamationmark.triangle" : daylight)
            icon = NSImage(systemSymbolName: symbol, accessibilityDescription: "TZSync")
        } else {
            icon = nil
        }
        player.update(style, night: daylight == "moon.stars.fill", override: icon)
        let message = syncing ? "正在同步…" : (feedback.isHidden ? "" : feedback.title)
        let tokens = display.usage.map { "今日用量  " + UsageSnapshot.format($0.today) + " · " + $0.status } ?? ""
        button?.toolTip = [message, snapshot?.summary ?? "正在读取…", tokens].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    @objc private func selectStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let choice = Companion(rawValue: raw) else { return }
        style = choice
        UserDefaults.standard.set(raw, forKey: Companion.preference)
        for item in styles.items where !item.isSeparatorItem { item.state = item === sender ? .on : .off }
        render()
    }

    @objc private func openOverview() {
        NSWorkspace.shared.open(UsageSnapshot.appURL)
    }

    @objc private func openController() {
        NSWorkspace.shared.open(appURL)
    }

    @objc private func syncNow() {
        guard !syncing, snapshot?.enabled == true else { return }
        reset?.cancel()
        feedback.isHidden = true
        syncing = true
        render()
        let app = appURL
        worker.async(qos: .userInitiated) {
            let error = Snapshot.synchronize(using: app)
            DispatchQueue.main.async { self.finishedSync(error: error) }
        }
    }

    private func finishedSync(error: String?) {
        syncing = false
        let icon = error == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        feedback.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        if let error {
            let reason = error.prefix { !"（：\n".contains($0) }.prefix(16)
            feedback.title = "手动同步失败 · \(reason)"
        } else {
            feedback.title = "手动同步成功"
        }
        let hadWarning = snapshot?.warning == true
        feedback.toolTip = error
        feedback.isHidden = false
        render()
        refresh()
        if error == nil && hadWarning {
            for delay in [1.2, 3.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    if self?.snapshot?.warning == true { self?.refresh() }
                }
            }
        }
        let reset = DispatchWorkItem { [weak self] in
            self?.feedback.isHidden = true
            self?.render()
        }
        self.reset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + (error == nil ? 8 : 25), execute: reset)
    }
}

let app = NSApplication.shared
let delegate = MenuDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
