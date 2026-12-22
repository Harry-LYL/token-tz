import Cocoa
import SwiftUI
import WebKit
import CoreFoundation
import Darwin

let supportDir = NSHomeDirectory() + "/Library/Application Support/TokenMenu"

func ensureAssets() {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: supportDir, withIntermediateDirectories: true)
    guard let web = Bundle.main.resourceURL?.appendingPathComponent("web") else { return }
    let statics = [
        "index.html", "menubar.html", "island.html", "echarts.min.js", "logo.png", "menubar-icon.png",
        "refresh.sh", "ccusage", "CCUSAGE-LICENSE", "usage_refresh.py"
    ]
    // The background refresh job can read these files during startup. Replace each
    // complete file atomically without touching user data or unrelated old files.
    for name in statics {
        let source = web.appendingPathComponent(name)
        let destination = supportDir + "/" + name
        guard fm.fileExists(atPath: source.path),
              !fm.contentsEqual(atPath: source.path, andPath: destination) else { continue }
        let staged = URL(fileURLWithPath: supportDir).appendingPathComponent(".asset-" + UUID().uuidString)
        do {
            try fm.copyItem(at: source, to: staged)
            guard rename(staged.path, destination) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? fm.removeItem(at: staged)
            NSLog("Could not update %@: %@", name, error.localizedDescription)
        }
    }
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: supportDir + "/refresh.sh")
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: supportDir + "/ccusage")
    if !fm.fileExists(atPath: supportDir + "/data.js"),
       let src = try? fm.contentsOfDirectory(atPath: web.path), src.contains("data.js") {
        try? fm.copyItem(at: web.appendingPathComponent("data.js"), to: URL(fileURLWithPath: supportDir + "/data.js"))
    }
}

func glassContainer(webView: WKWebView, size: NSSize, material: NSVisualEffectView.Material) -> NSView {
    let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    effect.material = material
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.wantsLayer = true
    effect.layer?.cornerRadius = 18
    effect.layer?.masksToBounds = true
    effect.autoresizingMask = [.width, .height]
    webView.frame = NSRect(origin: .zero, size: size)
    webView.translatesAutoresizingMaskIntoConstraints = false
    effect.addSubview(webView)
    NSLayoutConstraint.activate([
        webView.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
        webView.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
        
        webView.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
    ])
    return effect
}

func makeWebView(config: WKWebViewConfiguration, size: NSSize) -> WKWebView {
    let w = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
    w.setValue(false, forKey: "drawsBackground")
    w.underPageBackgroundColor = .clear
    return w
}

func todayTokens() -> Int {
    guard let raw = try? String(contentsOfFile: supportDir + "/data.js", encoding: .utf8) else { return 0 }
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    s = String(s.dropFirst("window.TOKEN_DATA=".count))
    if s.hasSuffix(";") { s.removeLast() }
    guard let data = s.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let daily = obj["daily"] as? [[String: Any]] else { return 0 }
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
    fmt.dateFormat = "yyyy-MM-dd"
    let today = fmt.string(from: Date())
    var total = 0
    for day in daily where (day["date"] as? String) == today {
        if let models = day["models"] as? [String: Int] { total += models.values.reduce(0, +) }
    }
    return total
}

func fmtTok(_ n: Int) -> String {
    if n >= 1_000_000_000 { return String(format: "%.2fB", Double(n)/1e9) }
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n)/1e6) }
    if n >= 1_000 { return String(format: "%.0fK", Double(n)/1e3) }
    return "\(n)"
}

// 胶囊本体视图：拖拽移动 / 拖右下角调大小 / 单击展开 / 悬停显隐
// A click on a status surface must not activate the app or raise the dashboard.
final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class IslandWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

class PillView: NSView {
    override func accessibilityPerformPress() -> Bool {
        guard let island, island.hovering, !island.consoleOpen, island.canShow() else { return false }
        island.toggle()
        return true
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Route clicks on the decorative glass and label through the same drag threshold.
        super.hitTest(point) == nil ? nil : self
    }
    weak var island: NotchIsland?
    private var downScreen = NSPoint.zero   // 屏幕绝对坐标，避免窗口移动导致坐标系跟随（抖动根因）
    private var startFrame = NSRect.zero
    private var mode: Mode = .none
    private enum Mode { case none, move, resize }

    override init(frame: NSRect) { super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with e: NSEvent) {
        guard let island, island.hovering, island.consoleOpen || island.canShow() else { return }
        island.isDragging = true
        downScreen = NSEvent.mouseLocation
        startFrame = window!.frame
        let local = convert(e.locationInWindow, from: nil)
        // 右下角 18×18 为调整大小手柄
        mode = (local.x > bounds.width - 18 && local.y < 18) ? .resize : .none
    }
    override func mouseDragged(with e: NSEvent) {
        guard island?.isDragging == true else { return }
        let cur = NSEvent.mouseLocation
        let dx = cur.x - downScreen.x
        let dy = cur.y - downScreen.y
        if mode == .none, hypot(dx, dy) > 3 { mode = .move }
        if mode == .move {
            window?.setFrameOrigin(NSPoint(x: startFrame.origin.x + dx, y: startFrame.origin.y + dy))
        } else if mode == .resize {
            let w = min(max(startFrame.width + dx, 90), 640)
            let h = min(max(startFrame.height - dy, 24), 160)
            window?.setFrame(NSRect(x: startFrame.origin.x, y: startFrame.origin.y + dy,
                                    width: w, height: h), display: true)
        }
    }
    override func mouseUp(with e: NSEvent) {
        guard let island, island.isDragging else { return }
        island.isDragging = false
        if mode == .none { island.toggle() } else { island.persistPill() }
        mode = .none
        island.checkHover(NSEvent.mouseLocation)   // 松手后按当前鼠标位置重新判定显隐
    }
}

// 触发区域虚线指示框（可拖动/可拖右下角改大小）
class DashedBorderView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    weak var island: NotchIsland?
    private var downScreen = NSPoint.zero
    private var startFrame = NSRect.zero
    private var resizing = false

    override func draw(_ r: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
        NSColor.systemOrange.withAlphaComponent(0.9).setStroke()
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        path.stroke()
        // 右下角手柄
        let grip = NSBezierPath(roundedRect: NSRect(x: bounds.width-14, y: 2, width: 12, height: 12), xRadius: 3, yRadius: 3)
        NSColor.systemOrange.withAlphaComponent(0.5).setFill()
        grip.fill()
    }

    override func mouseDown(with e: NSEvent) {
        downScreen = NSEvent.mouseLocation
        startFrame = window!.frame
        let local = convert(e.locationInWindow, from: nil)
        resizing = (local.x > bounds.width - 16 && local.y < 16)
    }
    override func mouseDragged(with e: NSEvent) {
        let cur = NSEvent.mouseLocation
        let dx = cur.x - downScreen.x, dy = cur.y - downScreen.y
        if resizing {
            let w = min(max(startFrame.width + dx, 40), 800)
            let h = min(max(startFrame.height - dy, 16), 120)
            window?.setFrame(NSRect(x: startFrame.origin.x, y: startFrame.origin.y + dy,
                                    width: w, height: h), display: true)
        } else {
            window?.setFrameOrigin(NSPoint(x: startFrame.origin.x + dx, y: startFrame.origin.y + dy))
        }
    }
    override func mouseUp(with e: NSEvent) {
        // 拖完写回 trig 参数
        if let isl = island, let win = window {
            isl.adoptTrigFrame(win.frame)
        }
    }
}

// ── 灵动岛 ──
class NotchIsland: NSResponder {
    var collapsedWin: NSWindow!
    var expandedWin: NSWindow!
    var glass: NSVisualEffectView!
    var label: NSTextField!
    var pill: PillView!
    var web: WKWebView!
    var closeMonitor: Any?
    var closeMonitorL: Any?
    var mouseMonitorG: Any?
    var mouseMonitorL: Any?
    var triggerIndicator: NSWindow?
    var notchX: CGFloat = 0, notchW: CGFloat = 200, insetTop: CGFloat = 32, screenMaxY: CGFloat = 0
    var islandScreen: NSScreen?
    var onExpand: (() -> Void)?
    var onVisibilityChange: ((Bool) -> Void)?
    var hovering = false
    var isDragging = false
    var consoleOpen = false   // 主面板控制台打开时，胶囊强制可见
    private var activation = IslandActivation()
    private var hoverTimer: Timer?

    let islandW: CGFloat = 660, islandH: CGFloat = 262
    private let ud = UserDefaults.standard

    func setup(config: WKWebViewConfiguration) {
        // 屏幕热插拔监听：外接屏接入/拔出/合盖时重新定位（或隐藏）灵动岛
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.collapsedWin == nil { self.attach(config: config) }
            else { self.relocate() }
        }
        attach(config: config)
    }

    private func attach(config: WKWebViewConfiguration) {
        // 灵动岛只挂带刘海的内置屏：无刘海的外接屏一律不出现
        guard let screen = pickIslandScreen() else { return }
        islandScreen = screen
        applyScreenGeometry(screen)

        // 折叠胶囊（位置尺寸可被用户拖拽调整并持久化）
        collapsedWin = makeIslandWindow(frame: pillFrame())
        pill = PillView(frame: NSRect(origin: .zero, size: pillFrame().size))
        pill.island = self
        pill.setAccessibilityElement(true)
        pill.setAccessibilityRole(.button)
        pill.setAccessibilityLabel("用量与时区摘要")
        collapsedWin.title = "灵动岛"
        glass = NSVisualEffectView(frame: pill.bounds)
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 8
        glass.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        glass.alphaValue = 0
        label = NSTextField(labelWithString: "⚡︎ --")
        label.textColor = NSColor(white: 0.15, alpha: 1)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.alignment = .center
        label.isSelectable = false
        label.isEditable = false
        // 不设 isEnabled=false——否则 macOS 渲染成禁用灰，看不见
        glass.addSubview(label)
        pill.addSubview(glass)
        let rc = NSClickGestureRecognizer(target: self, action: #selector(resetWhileEditing))
        rc.buttonMask = 0x2
        pill.addGestureRecognizer(rc)
        collapsedWin.contentView = pill
        layoutPillContent()
        // Keep the panel out of the window list until a deliberate hover.
        collapsedWin.ignoresMouseEvents = true

        // 展开面板（横向）
        expandedWin = makeIslandWindow(frame: expandedFrame())
        expandedWin.title = "用量与时区摘要"
        let eview = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: islandW + 16, height: insetTop + islandH + 8))
        eview.material = .popover
        eview.blendingMode = .behindWindow
        eview.state = .active
        eview.wantsLayer = true
        eview.layer?.cornerRadius = 16
        eview.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        web = IslandWebView(frame: NSRect(x: 0, y: 0, width: islandW, height: islandH), configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.navigationDelegate = NSApp.delegate as? WKNavigationDelegate
        web.frame = NSRect(x: 8, y: 4, width: islandW, height: islandH)
        web.loadFileURL(URL(fileURLWithPath: supportDir + "/island.html"),
                        allowingReadAccessTo: URL(fileURLWithPath: supportDir))
        eview.addSubview(web)
        expandedWin.contentView = eview

        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.collapse()
                self?.resetInteractivity()
            }
        }
        refreshLabel()
        // 双监听：global 看别家 App 上的鼠标，local 看自己窗口上的鼠标
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged,
                                           .otherMouseDragged, .flagsChanged]
        mouseMonitorG = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] e in
            self?.pointerChanged(e)
        }
        mouseMonitorL = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] e in
            self?.pointerChanged(e)
            return e
        }

        NotificationCenter.default.addObserver(forName: NSNotification.Name("TokenDataRefreshed"),
            object: nil, queue: .main) { _ in
            self.refreshLabel()
        }
    }

    // 只选带刘海的屏（MacBook 内置屏）；外接显示器 safeAreaInsets.top = 0 → 不显示
    func pickIslandScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
    }

    func applyScreenGeometry(_ screen: NSScreen) {
        let f = screen.frame
        screenMaxY = f.maxY
        insetTop = max(screen.safeAreaInsets.top, 24)
        if #available(macOS 12.0, *),
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            notchX = left.maxX
            notchW = f.width - left.width - right.width
        } else {
            notchX = f.midX - 100
        }
    }

    // 屏幕参数变化（插拔外接屏/合盖）：有刘海屏则重新定位，没有则隐藏
    func relocate() {
        guard collapsedWin != nil else { return }
        guard let screen = pickIslandScreen() else {
            islandScreen = nil
            collapse()
            resetInteractivity()
            return
        }
        islandScreen = screen
        applyScreenGeometry(screen)
        // 持久化的胶囊坐标只在仍落在刘海屏可视区时保留，否则回默认位（解决外屏坐标残留导致"丢失"）
        if !screen.visibleFrame.intersects(collapsedWin.frame) {
            collapsedWin.setFrame(defaultPillFrame(), display: true)
        }
        collapse()
        resetInteractivity()
        layoutPillContent()
    }

    // 默认：嵌在刘海正下方，顶边贴屏幕顶
    func defaultPillFrame() -> NSRect {
        let w = notchW * 0.92, h = insetTop + 20
        return NSRect(x: notchX + (notchW - w)/2, y: screenMaxY - h, width: w, height: h)
    }

    func pillFrame() -> NSRect {
        if ud.object(forKey: "pillX") != nil {
            let f = NSRect(x: ud.double(forKey: "pillX"), y: ud.double(forKey: "pillY"),
                          width: ud.double(forKey: "pillW"), height: ud.double(forKey: "pillH"))
            // 持久化坐标不在刘海屏可视区（外屏残留）→ 回默认刘海位
            if let s = islandScreen, s.visibleFrame.intersects(f) { return f }
        }
        return defaultPillFrame()
    }

    func persistPill() {
        guard collapsedWin != nil else { return }
        let fr = collapsedWin.frame
        ud.set(fr.origin.x, forKey: "pillX"); ud.set(fr.origin.y, forKey: "pillY")
        ud.set(fr.width, forKey: "pillW");  ud.set(fr.height, forKey: "pillH")
        layoutPillContent()
        NotificationCenter.default.post(name: NSNotification.Name("ConsoleStatePush"), object: nil)
    }

    @objc private func resetWhileEditing() {
        if consoleOpen { resetPill() }
    }

    func resetPill() {
        guard collapsedWin != nil else { return }
        for k in ["pillX","pillY","pillW","pillH","trigX","trigY","trigW","trigH","triggerScale"] { ud.removeObject(forKey: k) }
        collapsedWin.setFrame(defaultPillFrame(), display: true)
        layoutPillContent()
        if consoleOpen { showTriggerIndicator() }
        NotificationCenter.default.post(name: NSNotification.Name("ConsoleStatePush"), object: nil)
    }

    func layoutPillContent() {
        guard collapsedWin != nil else { return }
        let b = pill.bounds
        glass.frame = b
        // token 数值：胶囊下部可见区（顶部被刘海遮挡，放下面）
        label.frame = NSRect(x: 0, y: 3, width: b.width, height: 16)
    }

    // 控制台实时调参
    func applyConfig(key: String, value: CGFloat) {
        guard collapsedWin != nil, value.isFinite else { return }
        switch key {
        // —— 胶囊 ——
        case "pillW":
            var f = collapsedWin.frame
            f.origin.x += (f.width - value) / 2
            f.size.width = min(max(value, 90), 640)
            collapsedWin.setFrame(f, display: true); persistPill()
        case "pillH":
            var f = collapsedWin.frame
            f.origin.y += (f.height - value)
            f.size.height = min(max(value, 24), 160)
            collapsedWin.setFrame(f, display: true); persistPill()
        case "pillX":   // 相对刘海中心的水平偏移
            var f = collapsedWin.frame
            f.origin.x = notchX + notchW/2 + value - f.width/2
            collapsedWin.setFrame(f, display: true); persistPill()
        case "pillY":   // 距顶距离
            var f = collapsedWin.frame
            f.origin.y = screenMaxY - value - f.height
            collapsedWin.setFrame(f, display: true); persistPill()
        // —— 触发区 ——
        case "trigW": setTrig("trigW", min(max(value, 40), 800))
        case "trigH": setTrig("trigH", min(max(value, 16), 120))
        case "trigX": setTrig("trigX", value)
        case "trigY": setTrig("trigY", min(max(value, 0), 400))
        // —— 胶囊四边独立 ——
        case "pillL":
            var f = collapsedWin.frame; f.origin.x = value
            collapsedWin.setFrame(f, display: true); persistPill()
        case "pillR":
            var f = collapsedWin.frame
            f.size.width = min(max(value - f.origin.x, 40), 640)
            collapsedWin.setFrame(f, display: true); persistPill()
        case "pillT":
            var f = collapsedWin.frame
            f.origin.y = screenMaxY - value - f.height
            collapsedWin.setFrame(f, display: true); persistPill()
        case "pillB":
            var f = collapsedWin.frame
            f.size.height = min(max((screenMaxY - value) - f.origin.y, 24), 200)
            collapsedWin.setFrame(f, display: true); persistPill()
        // —— 触发区四边独立 ——
        case "trigL":
            let r = triggerRect()
            let cx = value + r.width/2
            setTrig("trigX", cx - (notchX + notchW/2))
        case "trigR":
            let r = triggerRect()
            setTrig("trigW", min(max(value - r.origin.x, 40), 800))
        case "trigT": setTrig("trigY", min(max(value, 0), 400))
        case "trigB":
            let y = ud.double(forKey: "trigY")
            setTrig("trigH", min(max(value - y, 16), 120))
        default: break
        }
        NotificationCenter.default.post(name: NSNotification.Name("ConsoleStatePush"), object: nil)
    }

    // 当前八向数值（屏幕点坐标），推给控制台显示
    func consoleState() -> [String: Int] {
        guard collapsedWin != nil else { return [:] }
        let f = collapsedWin.frame, r = triggerRect()
        return [
            "pillL": Int(f.minX), "pillR": Int(f.maxX),
            "pillT": Int(screenMaxY - f.maxY), "pillB": Int(screenMaxY - f.minY),
            "trigL": Int(r.minX), "trigR": Int(r.maxX),
            "trigT": Int(screenMaxY - r.maxY), "trigB": Int(screenMaxY - r.minY),
        ]
    }

    func expandedFrame() -> NSRect {
        let ew = islandW + 16, eh = insetTop + islandH + 8
        return NSRect(x: notchX - (ew - notchW)/2, y: screenMaxY - eh + insetTop, width: ew, height: eh)
    }

    func makeIslandWindow(frame: NSRect) -> NSWindow {
        let w = IslandPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        w.hidesOnDeactivate = false
        w.becomesKeyOnlyIfNeeded = true
        w.isReleasedWhenClosed = false
        w.level = .statusBar
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.collectionBehavior = [.transient, .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        w.animationBehavior = .none
        return w
    }

    func refreshLabel() {
        guard collapsedWin != nil else { return }
        label?.stringValue = "⚡︎ 今日 " + fmtTok(todayTokens())
    }

    func canShow() -> Bool {
        guard let screen = islandScreen else { return false }
        return NSEvent.modifierFlags.contains(.option) || IslandGuard.current(on: screen, pill: collapsedWin.frame) == .desktop
    }

    private func resetInteractivity() {
        activation.reset()
        hoverTimer?.invalidate()
        hoverTimer = nil
        isDragging = false
        let edit = consoleOpen && islandScreen != nil && NSApp.isActive
        hover(edit)
        if edit { showTriggerIndicator() } else { hideTriggerIndicator() }
    }

    private func pointerChanged(_ e: NSEvent) {
        // A modifier release can dismiss an already armed pill. A shortcut
        // alone must not summon one under a stationary pointer.
        if e.type == .flagsChanged && (!hovering || e.modifierFlags.contains(.option)) { return }
        checkHover(NSEvent.mouseLocation)
    }

    func checkHover(_ loc: NSPoint) {
        guard let screen = islandScreen, expandedWin?.isVisible != true,
              !consoleOpen, !isDragging else { return }
        activation.update(at: loc, now: ProcessInfo.processInfo.systemUptime, screen: screen.frame,
                          trigger: triggerRect(), pill: collapsedWin.frame,
                          option: NSEvent.modifierFlags.contains(.option),
                          pressed: NSEvent.pressedMouseButtons != 0,
                          protection: IslandGuard.current(on: screen, pill: collapsedWin.frame))
        hover(activation.visible)
        // The timer exists only during dwell or while the pill is visible.
        // Sampling modifier flags also works if global key monitoring is denied.
        if activation.needsTimer {
            if hoverTimer == nil {
                hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                    self?.checkHover(NSEvent.mouseLocation)
                }
            }
        } else {
            hoverTimer?.invalidate()
            hoverTimer = nil
        }
    }

    // 触发区：宽/高/左右偏移/距顶 四参数独立可调，UD 持久化
    func triggerRect() -> NSRect {
        if ud.object(forKey: "trigW") != nil {
            let w = ud.double(forKey: "trigW"), h = ud.double(forKey: "trigH")
            let cx = notchX + notchW/2 + ud.double(forKey: "trigX")
            let y = screenMaxY - ud.double(forKey: "trigY") - h
            let saved = NSRect(x: cx - w/2, y: y, width: w, height: h)
            if islandScreen?.frame.intersects(saved) == true { return saved }
        }
        if ud.object(forKey: "trigW") == nil, ud.object(forKey: "triggerScale") != nil {
            // Keep older installations' scale until the user restores defaults.
            let scale = min(2, max(0.1, ud.double(forKey: "triggerScale")))
            return NSRect(x: notchX, y: screenMaxY - insetTop, width: notchW, height: insetTop)
                .insetBy(dx: notchW * (1 - scale) / 2, dy: insetTop * (1 - scale) / 2)
        }
        let w = min(76, notchW * 0.50), h = min(18, insetTop - 4)
        return NSRect(x: notchX + (notchW - w)/2, y: screenMaxY - 4 - h, width: w, height: h)
    }

    // 虚线框被手动拖拽后，把 frame 折算回 trigX/trigY/trigW/trigH 存储
    func adoptTrigFrame(_ f: NSRect) {
        ud.set(f.width, forKey: "trigW"); ud.set(f.height, forKey: "trigH")
        ud.set(f.midX - (notchX + notchW/2), forKey: "trigX")
        ud.set(screenMaxY - f.maxY, forKey: "trigY")
        NotificationCenter.default.post(name: NSNotification.Name("ConsoleStatePush"), object: nil)
    }

    func setTrig(_ k: String, _ v: Double) {
        // 首次调整前先把当前默认值写进 UD，避免跳变
        if ud.object(forKey: "trigW") == nil {
            let r = triggerRect()
            ud.set(r.width, forKey: "trigW"); ud.set(r.height, forKey: "trigH")
            ud.set(r.midX - (notchX + notchW/2), forKey: "trigX")
            ud.set(screenMaxY - r.maxY, forKey: "trigY")
        }
        ud.set(v, forKey: k)
        if consoleOpen { showTriggerIndicator() }
    }

    func setConsoleOpen(_ open: Bool) {
        guard collapsedWin != nil else { return }
        consoleOpen = open
        resetInteractivity()
    }

    func showTriggerIndicator() {
        guard collapsedWin != nil, islandScreen != nil, consoleOpen, NSApp.isActive else { return }
        if triggerIndicator == nil {
            let w = makeIslandWindow(frame: triggerRect())
            let v = DashedBorderView(frame: NSRect(origin: .zero, size: triggerRect().size))
            v.island = self
            w.contentView = v
            triggerIndicator = w
        } else {
            triggerIndicator?.setFrame(triggerRect(), display: true)
        }
        triggerIndicator?.orderFrontRegardless()
    }

    func hideTriggerIndicator() {
        triggerIndicator?.orderOut(nil)
    }

    private func hover(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
        collapsedWin.ignoresMouseEvents = !inside
        glass.alphaValue = inside ? 1 : 0
        if inside {
            collapsedWin.orderFrontRegardless()
        } else {
            collapsedWin.orderOut(nil)
        }
    }

    @objc func toggle() {
        guard collapsedWin != nil else { return }
        if expandedWin.isVisible { collapse() } else { expand() }
    }

    func expand() {
        guard let expandedWin, !expandedWin.isVisible, hovering, !consoleOpen, canShow() else { return }
        resetInteractivity()
        onExpand?()
        // Use the final hit area immediately, even on a rapid second click.
        expandedWin.setFrame(expandedFrame(), display: true)
        expandedWin.orderFrontRegardless()
        onVisibilityChange?(true)
        let down: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        closeMonitor = NSEvent.addGlobalMonitorForEvents(matching: down) { [weak self] _ in
            self?.collapse()
        }
        closeMonitorL = NSEvent.addLocalMonitorForEvents(matching: down) { [weak self] event in
            guard let self else { return event }
            if event.window !== self.expandedWin && event.window !== self.collapsedWin {
                self.collapse()
            } else if event.window === self.expandedWin, event.type == .leftMouseDown,
                      abs(event.locationInWindow.x - self.expandedWin.frame.width / 2) < self.notchW / 2,
                      event.locationInWindow.y >= self.islandH + 8 - self.insetTop {
                self.collapse()
                return nil
            }
            return event
        }
    }

    // Remove both monitors before ordering out. A delayed animation completion
    // must never close a newly opened panel or cover the main window.
    func collapse() {
        if let m = closeMonitor { NSEvent.removeMonitor(m); closeMonitor = nil }
        if let m = closeMonitorL { NSEvent.removeMonitor(m); closeMonitorL = nil }
        guard expandedWin?.isVisible == true else { return }
        expandedWin.orderOut(nil)
        // Don't rearm under a stationary pointer after dismissal.
        resetInteractivity()
        onVisibilityChange?(false)
    }
}

class WindowDragView: NSView {
    override func mouseDragged(with e: NSEvent) { window?.performDrag(with: e) }
    override func mouseDown(with e: NSEvent) {}
}

// Collect usage in the background without activating the window.
final class UsageRefresher {
    var process: Process?
    var timer: Timer?
    var lastAttempt: TimeInterval = 0
    var signature = ""

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.pollUsage() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.pollUsage() }
    }

    func modification(_ name: String) -> TimeInterval {
        let attrs = try? FileManager.default.attributesOfItem(atPath: supportDir + "/" + name)
        return (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    }

    func snapshotSignature() -> String {
        let day = Int((Date().timeIntervalSince1970 + 8 * 3600) / 86400)
        return "\(modification("data.js"))-\(modification("usage-refresh-status.json"))-\(day)"
    }

    func externallyRefreshing(now: TimeInterval) -> Bool {
        let status = "usage-refresh-status.json"
        guard now - modification(status) < 240,
              let data = try? Data(contentsOf: URL(fileURLWithPath: supportDir + "/" + status)),
              let state = try? JSONSerialization.jsonObject(with: data) as? [String:Any] else { return false }
        return state["state"] as? String == "refreshing"
    }

    func notify() {
        signature = snapshotSignature()
        NotificationCenter.default.post(name: NSNotification.Name("TokenDataRefreshed"), object: nil)
    }

    func pollUsage(now: TimeInterval = Date().timeIntervalSince1970) {
        let next = snapshotSignature()
        if next != signature { notify() }
        // launchd owns the normal 5-minute cadence. Allow its scan to finish before fallback.
        let installed = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/local.token-dashboard.refresh.plist")
        let threshold: TimeInterval = installed ? 390 : 300
        if process == nil && now - modification("data.js") >= threshold &&
           now - modification("usage-refresh-status.json") >= 300 && now - lastAttempt >= 300 { refresh() }
    }

    func refresh() {
        guard process == nil, !externallyRefreshing(now: Date().timeIntervalSince1970) else { notify(); return }
        lastAttempt = Date().timeIntervalSince1970
        let p = Process(); process = p
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [supportDir + "/refresh.sh"]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        p.environment = environment
        let log = supportDir + "/usage-refresh.log"
        if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil) }
        if let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: log)) {
            handle.seekToEndOfFile(); p.standardOutput = handle; p.standardError = handle
        }
        p.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                guard let self = self, self.process === ended else { return }
                self.process = nil; self.notify()
            }
        }
        do {
            try p.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                if self?.process === p { self?.notify() }
            }
        } catch { process = nil; notify() }
    }
}

class Handler: NSObject, WKScriptMessageHandler {
    weak var appDelegate: AppDelegate?
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, m.frameInfo.request.url?.isFileURL == true,
              let action = m.body as? String else { return }
        if let appDelegate, let source = m.webView, source === appDelegate.island.web {
            guard appDelegate.island.expandedWin?.isVisible == true else { return }
            switch action {
            case "open": appDelegate.showMainWindow()
            case "collapse": appDelegate.island.collapse()
            case "refreshAll": appDelegate.workspace.refreshAll()
            default: break
            }
            return
        }
        if action.hasPrefix("summary:") {
            guard let appDelegate, m.webView === appDelegate.mainWeb else { return }
            appDelegate.workspace.selection = Selection.parse(action)
            return
        }
        if action == "window:minimize" { appDelegate?.minimizeMainWindow(); return }
        if action == "window:quit" { appDelegate?.quitApplication(nil); return }
        if action.hasPrefix("cfg:") { appDelegate?.handleConfig(action); return }
        if action == "drag" {
            if let ev = NSApp.currentEvent, ev.type == .leftMouseDown || ev.type == .leftMouseDragged {
                appDelegate?.mainWindow?.performDrag(with: ev)
            }
        }
        else if action == "open" || action == "overview" { appDelegate?.showMainWindow() }
        else if action == "refreshAll" { appDelegate?.workspace.refreshAll() }
        else if action == "refresh" { appDelegate?.usage.refresh() }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    let handler = Handler()
    let island = NotchIsland()
    let usage = UsageRefresher()
    var mainWindow: NSWindow?
    var mainWeb: WKWebView?
    var homeUsageConstraints: [NSLayoutConstraint] = []
    var homeCompactConstraint: NSLayoutConstraint?
    let workspace = WorkspaceModel()
    var zoneTimer: Timer?
    var onSnapshot: ((Data, Data) -> Void)?

    func sharedConfig() -> WKWebViewConfiguration {
        let conf = WKWebViewConfiguration()
        conf.userContentController.add(handler, name: "tokenAction")
        return conf
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        ensureAssets()
        handler.appDelegate = self
        let menu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu(title: "用量与时区")
        let quitItem = NSMenuItem(title: "退出 用量与时区", action: #selector(quitApplication(_:)), keyEquivalent: "q")
        quitItem.target = self
        applicationMenu.addItem(quitItem)
        applicationItem.submenu = applicationMenu
        menu.addItem(applicationItem)
        NSApp.mainMenu = menu
        let args = CommandLine.arguments
        workspace.openIsland = { [weak self] in
            self?.mainWeb?.evaluateJavaScript("window.showIslandSettings?.()", completionHandler: nil)
        }
        workspace.closePanels = { [weak self] in
            self?.mainWeb?.evaluateJavaScript("window.closePopups?.()", completionHandler: nil)
        }
        workspace.collect = { [weak self] in
            self?.workspace.refreshing = true
            self?.usage.refresh()
        }
        workspace.onZones = { [weak self] zones in self?.pushZones(zones) }
        onSnapshot = { [weak self] data, status in
            guard let self else { return }
            self.workspace.usage = UsageSnapshot.parse(data, status: status)
            self.workspace.refreshing = self.usage.process != nil
        }
        island.onVisibilityChange = { [weak self] expanded in
            self?.recordMainWindowState(expanded ? "island_open" : "island_closed")
        }
        island.onExpand = { [weak self] in
            guard let self else { return }
            // When switching from an active dashboard to the compact panel,
            // keep filters alive and avoid showing two overlapping surfaces.
            // Background and minimized dashboards are left exactly as they were.
            if let w = self.mainWindow, w.isKeyWindow, w.isVisible, !w.isMiniaturized,
               w.frame.intersects(self.island.expandedFrame()) {
                self.workspace.settingsOpen = false
                self.workspace.closePanels()
                w.orderOut(nil)
                self.workspace.active = false
            }
            self.usage.pollUsage()
            self.workspace.readZones()
        }
        island.setup(config: sharedConfig())
        applicationDidFinishLaunchingPushHook()

        NotificationCenter.default.addObserver(forName: NSNotification.Name("TokenDataRefreshed"),
            object: nil, queue: .main) { _ in
            self.pushUsageData()
        }

        // Load status/UI in the background. Only an explicit open/reopen may take focus.
        prepareMainWindow()
        usage.start()
        workspace.readZones()
        zoneTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.workspace.active || self.island.expandedWin?.isVisible == true {
                self.workspace.readZones()
            }
        }
        zoneTimer?.tolerance = 1
        if !args.contains("--menubar-only") {
            showMainWindow()
        } else {
            recordMainWindowState("startup_hidden")
        }
    }

    // Synchronize once WKWebView has installed its JS handlers, even if the first
    // background poll ran before navigation completed.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === mainWeb { pushUsageData() }
        else if webView === island.web {
            pushUsageData(islandOnly: true)
            if let state = workspace.zones { pushZones(state) }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    func pushZones(_ state: Snapshot) {
        let info: [String:Any] = ["app": state.application, "clock": state.clock,
                                 "health": state.state, "ok": state.enabled && !state.warning && !state.interval.isEmpty]
        guard let data = try? JSONSerialization.data(withJSONObject: info) else { return }
        island.web?.evaluateJavaScript("window.updateTimeZones?.(\(String(decoding: data, as: UTF8.self)))", completionHandler: nil)
    }

    func pushUsageData(islandOnly: Bool = false) {
        guard let raw = try? String(contentsOfFile: supportDir + "/data.js", encoding: .utf8) else { return }
        var json = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard json.hasPrefix("window.TOKEN_DATA=") else { return }
        json = String(json.dropFirst("window.TOKEN_DATA=".count))
        if json.hasSuffix(";") { json.removeLast() }
        guard let data = json.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) != nil else { return }
        var status = "{}"
        if let bytes = try? Data(contentsOf: URL(fileURLWithPath: supportDir + "/usage-refresh-status.json")),
           (try? JSONSerialization.jsonObject(with: bytes)) != nil, let value = String(data: bytes, encoding: .utf8) { status = value }
        if !islandOnly { onSnapshot?(data, Data(status.utf8)) }
        let script = "window.refreshTokenUsage ? window.refreshTokenUsage(\(json),\(status)) : null"
        island.web?.evaluateJavaScript(script, completionHandler: nil)
        guard !islandOnly, let web = mainWeb else { return }
        web.evaluateJavaScript(script) { value, error in
            guard error == nil, let record = value as? [String: Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: record) else { return }
            try? bytes.write(to: URL(fileURLWithPath: supportDir + "/usage-ui-state.json"), options: .atomic)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationDidResignActive(_ notification: Notification) {
        // Editing temporarily makes the dashed outline draggable. Never leave
        // that extra hit target sitting over a browser after switching apps.
        if island.consoleOpen {
            island.setConsoleOpen(false)
            workspace.closePanels()
        }
    }

    @objc func quitApplication(_ sender: Any?) {
        NSApp.terminate(sender)
    }

    func applicationDidFinishLaunchingPushHook() {
        NotificationCenter.default.addObserver(forName: NSNotification.Name("ConsoleStatePush"),
            object: nil, queue: .main) { _ in self.pushConsoleState() }
    }

    func pushConsoleState() {
        guard let web = mainWeb else { return }
        let st = island.consoleState()
        let pairs = st.map { "\"\($0.key)\":\($0.value)" }.joined(separator: ",")
        web.evaluateJavaScript("window.consoleSync && consoleSync({\(pairs)});", completionHandler: nil)
    }

    func handleConfig(_ action: String) {
        let parts = action.split(separator: ":")
        guard parts.count == 3 else { return }
        if parts[1] == "resetAll" { island.resetPill(); return }
        if parts[1] == "console" {
            island.setConsoleOpen(parts[2] == "1")
            if parts[2] == "1" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.pushConsoleState() } }
            return
        }
        guard let v = Double(parts[2]) else { return }
        island.applyConfig(key: String(parts[1]), value: CGFloat(v))
    }

    func showMainWindow() {
        prepareMainWindow()
        guard let window = mainWindow else { return }
        island.collapse()
        if window.isMiniaturized { window.deminiaturize(nil) }
        workspace.active = true
        workspace.readZones()
        usage.pollUsage()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        recordMainWindowState("workspace")
    }

    func minimizeMainWindow() {
        guard let window = mainWindow else { return }
        island.setConsoleOpen(false)
        workspace.closePanels()
        if window.isVisible && !window.isMiniaturized { window.miniaturize(nil) }
        // Accessory/custom-titlebar windows may refuse miniaturization. Hide without releasing the WebView.
        if window.isVisible { window.orderOut(nil) }
        workspace.active = false
        recordMainWindowState("minimize")
    }

    func recordMainWindowState(_ event: String) {
        guard let window = mainWindow else { return }
        let state: [String: Any] = ["event": event, "minimized": window.isMiniaturized,
                                   "visible": window.isVisible, "islandExpanded": island.expandedWin?.isVisible == true,
                                   "mainKey": window.isKeyWindow, "time": Date().timeIntervalSince1970]
        guard let data = try? JSONSerialization.data(withJSONObject: state) else { return }
        try? data.write(to: URL(fileURLWithPath: supportDir + "/window-state.json"), options: .atomic)
    }

    func prepareMainWindow() {
        guard mainWindow == nil else { return }
        let size = NSSize(width: 1180, height: 760)
        mainWeb = makeWebView(config: sharedConfig(), size: size)
        mainWeb?.navigationDelegate = self
        let file = URL(fileURLWithPath: supportDir + "/index.html")
        mainWeb?.loadFileURL(URL(string: "#embedded", relativeTo: file)!.absoluteURL,
                             allowingReadAccessTo: URL(fileURLWithPath: supportDir))
        let content = glassContainer(webView: mainWeb!, size: size, material: .underWindowBackground)

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "用量与时区"
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.backgroundColor = .clear
        w.isOpaque = false
        w.titlebarAppearsTransparent = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = false
        w.standardWindowButton(.miniaturizeButton)?.isEnabled = true
        w.minSize = NSSize(width: 960, height: 640)
        w.isReleasedWhenClosed = false
        let home = NSHostingView(rootView: Workspace(model: workspace))
        home.sizingOptions = []
        home.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(home)
        let height = home.heightAnchor.constraint(equalTo: content.heightAnchor, multiplier: 0.20, constant: 77)
        height.priority = .defaultHigh
        let maxH = home.heightAnchor.constraint(lessThanOrEqualToConstant: 253)
        let minH = home.heightAnchor.constraint(greaterThanOrEqualToConstant: 205)
        homeUsageConstraints = [maxH, minH, height]
        homeCompactConstraint = home.heightAnchor.constraint(equalToConstant: 66)
        NSLayoutConstraint.activate([
            home.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            home.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            home.topAnchor.constraint(equalTo: content.topAnchor),
            mainWeb!.topAnchor.constraint(equalTo: home.bottomAnchor)
        ] + homeUsageConstraints)
        w.contentView = content
        let dragBar = WindowDragView(frame: NSRect(x: 0, y: size.height - 14, width: size.width, height: 14))
        dragBar.autoresizingMask = [.width, .minYMargin]
        content.addSubview(dragBar)
        w.center()
        // 主窗口被关闭时同步关掉灵动岛控制台，否则胶囊会被强制常显、失去自动隐藏
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            self?.workspace.active = false
            self?.workspace.closePanels()
            self?.island.setConsoleOpen(false)
        }
        mainWindow = w
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: .main) { [weak self] _ in
            self?.island.collapse()
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didMiniaturizeNotification, object: w, queue: .main) { [weak self] note in
            guard let self = self, let window = note.object as? NSWindow,
                  self.mainWindow === window, window.isMiniaturized else { return }
            self.island.setConsoleOpen(false)
            self.workspace.closePanels()
            if window.isVisible { window.orderOut(nil) }
            self.workspace.active = false
            self.recordMainWindowState("did_minimize")
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: w, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.island.collapse()
            self.workspace.active = true
            self.workspace.readZones()
        }
    }

    func setCompactHeader(_ compact: Bool) {
        guard workspace.compactMode != compact else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            workspace.compactMode = compact
        }
        guard let content = mainWindow?.contentView else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ctx.allowsImplicitAnimation = true
            if compact {
                NSLayoutConstraint.deactivate(homeUsageConstraints)
                homeCompactConstraint?.isActive = true
            } else {
                homeCompactConstraint?.isActive = false
                NSLayoutConstraint.activate(homeUsageConstraints)
            }
            content.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self] in
            self?.mainWeb?.evaluateJavaScript("window.dispatchEvent(new Event('resize'))", completionHandler: nil)
        })
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let del = AppDelegate()
app.delegate = del
app.run()
