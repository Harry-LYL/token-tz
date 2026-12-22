import AppKit

/// All geometry below is in AppKit screen points, including when the built-in
/// display isn't the primary display. Only public window metadata is needed.
enum IslandGuard: String {
    case desktop, fullScreen, browserAtTop, unknown

    struct Window {
        let frame: CGRect
        let front: Bool
    }

    static func classify(screen: CGRect, topInset: CGFloat, notch: CGRect,
                         browser: Bool, windows: [Window], pill: CGRect = .null) -> Self {
        let top = screen.maxY - topInset - 5
        var browserAtTop = false
        for w in windows {
            let overlap = w.frame.intersection(screen)
            guard !overlap.isEmpty else { continue }
            // Full screen can start *below* the camera. Include split view,
            // regardless of which display currently owns keyboard focus.
            if overlap.maxY >= top, overlap.minY <= screen.minY + 4, overlap.width >= screen.width * 0.30 {
                return .fullScreen
            }
            // Window tiling can leave a gutter below the menu bar. Also protect
            // tabs under a customized pill that extends beyond the camera.
            if browser && w.front {
                let nearCamera = overlap.maxY >= screen.maxY - topInset - 24 &&
                    overlap.minX < notch.maxX && overlap.maxX > notch.minX
                if nearCamera || overlap.intersects(pill) { browserAtTop = true }
            }
        }
        if browserAtTop { return .browserAtTop }
        if browser && !windows.contains(where: { $0.front }) { return .unknown }
        return .desktop
    }

    static func isBrowser(_ app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL, let bundle = Bundle(url: url),
              let types = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
            return false
        }
        return types.contains {
            ($0["CFBundleURLSchemes"] as? [String])?.contains(where: { $0.lowercased() == "https" }) == true
        }
    }

    static func current(on screen: NSScreen, pill: CGRect = .null) -> Self {
        guard let primary = NSScreen.screens.first, let front = NSWorkspace.shared.frontmostApplication,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]], !rows.isEmpty else {
            return .unknown
        }
        let windows = rows.compactMap { row -> Window? in
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let data = row[kCGWindowBounds as String] as? NSDictionary,
                  var frame = CGRect(dictionaryRepresentation: data) else { return nil }
            frame.origin.y = primary.frame.maxY - frame.maxY
            return Window(frame: frame, front: pid == front.processIdentifier)
        }
        let f = screen.frame
        let left = screen.auxiliaryTopLeftArea?.maxX ?? f.midX - 100
        let right = screen.auxiliaryTopRightArea?.minX ?? f.midX + 100
        let inset = max(screen.safeAreaInsets.top, f.maxY - screen.visibleFrame.maxY)
        return classify(screen: f, topInset: inset,
                        notch: CGRect(x: left, y: f.maxY - inset, width: right - left, height: inset),
                        browser: isBrowser(front), windows: windows, pill: pill)
    }
}

/// A pointer entering the trigger never opens the panel. After deliberate dwell,
/// only the visible pill becomes clickable. A protected space also needs Option.
struct IslandActivation {
    private enum State {
        case idle, waiting(CGPoint, TimeInterval), blocked, visible(option: Bool)
    }
    private var state: State = .idle
    private var nextCheck: TimeInterval = 0
    static let dwell: TimeInterval = 0.30

    var visible: Bool {
        if case .visible = state { return true }
        return false
    }
    var needsTimer: Bool {
        if case .waiting = state { return true }
        return visible
    }

    mutating func reset() { state = .idle }

    mutating func update(at p: CGPoint, now: TimeInterval, screen: CGRect, trigger: CGRect, pill: CGRect,
                         option: Bool, pressed: Bool, protection: @autoclosure () -> IslandGuard) {
        // The very top pixel sometimes reports exactly maxY (outside CGRect).
        let p = p.y == screen.maxY ? CGPoint(x: p.x, y: p.y.nextDown) : p
        guard !pressed, screen.contains(p), option || p.y < screen.maxY - 2 else {
            reset()
            return
        }
        if case let .visible(locked) = state {
            guard (!locked || option), trigger.contains(p) || pill.contains(p) else {
                reset()
                return
            }
            if !locked && now >= nextCheck {
                nextCheck = now + 0.35
                if protection() != .desktop { state = option ? .visible(option: true) : .blocked }
            }
            return
        }
        guard trigger.contains(p) else { reset(); return }
        if option {
            state = .visible(option: true)
            return
        }
        if case .blocked = state { return }
        if case let .waiting(anchor, start) = state, hypot(p.x - anchor.x, p.y - anchor.y) <= 5 {
            if now - start >= Self.dwell {
                state = protection() == .desktop ? .visible(option: false) : .blocked
                nextCheck = now + 0.35
            }
        } else {
            state = .waiting(p, now)
        }
    }
}
