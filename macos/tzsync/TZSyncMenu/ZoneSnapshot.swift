import Cocoa

/// 概览和菜单仅查询本机状态。所有命令都在后台队列执行，只有用户点击同步才发起网络请求。
func runZoneCommand(_ path: String, _ arguments: [String], timeout: TimeInterval = 3) -> (Int32, String) {
    autoreleasepool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        defer {
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
        }
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, "") }
        try? pipe.fileHandleForWriting.close()

        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        watchdog.schedule(deadline: .now() + timeout)
        watchdog.setEventHandler {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        watchdog.resume()
        defer { watchdog.cancel() }
        // 先排空管道，避免 launchctl print 输出较大时父子进程互相等待。
        let data = try? (pipe.fileHandleForReading.readToEnd() ?? Data())
        process.waitUntilExit()
        guard process.terminationReason == .exit, let data else { return (-2, "") }
        return (process.terminationStatus, String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

private struct Settings: Decodable {
    let installed, autoStart: Bool?
    let interval: Int?
    let lastIP, lastCity, lastCountry: String?
    let homeTZ, lastTZ, lastDaemonCheck, lastDaemonAttempt, lastDaemonError: String?
}

struct Snapshot {
    let application, clock, state, detail, interval: String
    let warning, enabled: Bool
    let seconds: Int
    let automatic: Bool
    let expected, home, ip, city, country: String?
    var lastAttempt: Date? = nil

    func remaining(at now: Date) -> Int? {
        guard enabled, automatic, !warning, let lastAttempt else { return nil }
        let elapsed = max(0, now.timeIntervalSince(lastAttempt))
        return max(0, seconds - Int(elapsed.rounded(.down)))
    }

    var shortCode: String {
        // Unicode case conversion can expand a single character into two letters.
        guard let country, country.utf8.count == 2,
              country.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else { return "TZ" }
        return country.uppercased()
    }

    func dayIcon(at now: Date) -> String {
        guard let zone = TimeZone(identifier: application) else { return "globe" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        switch cal.component(.hour, from: now) {
        case 6..<8: return "sunrise.fill"
        case 8..<17: return "sun.max.fill"
        case 17..<19: return "sunset.fill"
        default: return "moon.stars.fill"
        }
    }

    var summary: String { "\(state)  \(interval)\n\(detail)\n应用时区  \(application)\n时钟时区  \(clock)" }

    static func load() -> Snapshot {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TZSync/config.json")
        let config = try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: url))
        let (code, env) = runZoneCommand("/bin/launchctl", ["getenv", "TZ"])
        let application = code == 0 ? (env.isEmpty ? "未设置" : env) : "读取失败"
        let path = URL(fileURLWithPath: "/etc/localtime").resolvingSymlinksInPath().path
        let clock = path.range(of: "/zoneinfo/").map { String(path[$0.upperBound...]) } ?? "读取失败"
        let seconds = max(60, config?.interval ?? 60)
        let enabled = config?.installed == true
        let automatic = enabled && config?.autoStart != false

        let iso = ISO8601DateFormatter()
        let last = config?.lastDaemonCheck.flatMap(iso.date(from:))
        let attempt = config?.lastDaemonAttempt.flatMap(iso.date(from:))

        func status(_ text: String, _ detail: String, warning: Bool = false) -> Snapshot {
            Snapshot(application: application, clock: clock, state: text, detail: detail,
                     interval: automatic ? "每 \(seconds) 秒" : "", warning: warning, enabled: enabled,
                     seconds: seconds, automatic: automatic,
                     expected: config?.lastTZ, home: config?.homeTZ, ip: config?.lastIP, city: config?.lastCity, country: config?.lastCountry,
                     lastAttempt: attempt ?? last)
        }
        guard let config else { return status("无法读取配置", "打开 TZSync 查看设置", warning: true) }
        guard enabled else { return status("尚未启用", "请先打开 TZSync 完成设置") }
        guard automatic else { return status("后台同步已关闭", "仅在 TZSync 打开时自动同步") }

        let now = Date()
        func stamp(_ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.timeZone = TimeZone(identifier: clock) ?? .current
            formatter.dateFormat = "MM-dd HH:mm:ss"
            return formatter.string(from: date)
        }
        let detail = last.map { "上次成功  \(stamp($0))" }
            ?? attempt.map { "最近尝试  \(stamp($0))" } ?? "等待首次同步"
        let (rc, info) = runZoneCommand("/bin/launchctl", ["print", "gui/\(getuid())/com.harry.tzsync.agent"])
        guard rc == 0 else {
            return status(rc == 113 ? "后台未运行" : "无法读取后台状态", detail, warning: true)
        }
        guard info.contains("state = running") else { return status("后台未运行", detail, warning: true) }
        if let error = config.lastDaemonError, !error.isEmpty, (attempt ?? now) >= (last ?? .distantPast) {
            let reason: String
            if let last {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TimeZone(identifier: clock) ?? .current
                let label = cal.isDateInToday(last) ? String(stamp(last).suffix(8)) : String(stamp(last).prefix(11))
                reason = "\(error) · 上次 \(label)"
            } else {
                reason = error
            }
            return status("后台同步失败", reason, warning: true)
        }
        guard let last else { return status("后台已启动", detail) }
        if now.timeIntervalSince(last) > Double(seconds) * 2 + 30 {
            return status("后台同步超时", detail, warning: true)
        }
        if code != 0 || env.isEmpty || application != config.lastTZ || clock != config.homeTZ {
            return status("时区待核对", detail, warning: true)
        }
        return status("后台同步正常", detail)
    }
}

extension Snapshot {
    static func synchronize(using app: URL) -> String? {
        let path = app.appendingPathComponent("Contents/MacOS/TZSync").path
        let (code, output) = runZoneCommand(path, ["--apply"], timeout: 95)
        let json = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
        if code == 0 && json?["ok"] as? Bool == true { return nil }
        return json?["error"] as? String ?? (code == -2 ? "同步超时" : "请检查 TZSync 日志")
    }
}
