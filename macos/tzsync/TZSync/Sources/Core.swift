import Foundation
import Darwin
import SystemConfiguration
import UserNotifications

// MARK: - 系统时区（不受 TZ 环境变量影响）

func systemTimeZoneIdentifier() -> String {
    let resolved = URL(fileURLWithPath: "/etc/localtime").resolvingSymlinksInPath().path
    if let r = resolved.range(of: "/zoneinfo/") {
        return String(resolved[r.upperBound...])
    }
    return TimeZone.current.identifier
}

// MARK: - 配置

struct Config: Codable {
    enum CodingKeys: String, CodingKey {
        case homeTZ, homeCountry, overrides, interval, installed, autoStart, notifications
        case detectedTZ, lastTZ, lastIP, lastCountry, lastCity, lastCheck, lastDaemonCheck
        case lastSource, lastDaemonAttempt, lastDaemonError
        case originalSystemTZ, originalAutoTZ, originalEnvTZ
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        homeTZ = (try? c.decodeIfPresent(String.self, forKey: .homeTZ)) ?? systemTimeZoneIdentifier()
        homeCountry = (try? c.decodeIfPresent(String.self, forKey: .homeCountry)) ?? "CN"
        overrides = (try? c.decodeIfPresent([String: String].self, forKey: .overrides)) ?? [:]
        interval = (try? c.decodeIfPresent(Int.self, forKey: .interval)) ?? 60
        installed = (try? c.decodeIfPresent(Bool.self, forKey: .installed)) ?? false
        autoStart = (try? c.decodeIfPresent(Bool.self, forKey: .autoStart)) ?? true
        notifications = (try? c.decodeIfPresent(Bool.self, forKey: .notifications)) ?? true
        detectedTZ = try? c.decodeIfPresent(String.self, forKey: .detectedTZ)
        lastTZ = try? c.decodeIfPresent(String.self, forKey: .lastTZ)
        lastIP = try? c.decodeIfPresent(String.self, forKey: .lastIP)
        lastCountry = try? c.decodeIfPresent(String.self, forKey: .lastCountry)
        lastCity = try? c.decodeIfPresent(String.self, forKey: .lastCity)
        lastCheck = try? c.decodeIfPresent(String.self, forKey: .lastCheck)
        lastDaemonCheck = try? c.decodeIfPresent(String.self, forKey: .lastDaemonCheck)
        lastSource = try? c.decodeIfPresent(String.self, forKey: .lastSource)
        lastDaemonAttempt = try? c.decodeIfPresent(String.self, forKey: .lastDaemonAttempt)
        lastDaemonError = try? c.decodeIfPresent(String.self, forKey: .lastDaemonError)
        originalSystemTZ = try? c.decodeIfPresent(String.self, forKey: .originalSystemTZ)
        originalAutoTZ = try? c.decodeIfPresent(Bool.self, forKey: .originalAutoTZ)
        originalEnvTZ = try? c.decodeIfPresent(String.self, forKey: .originalEnvTZ)
    }
    var homeTZ: String = systemTimeZoneIdentifier()
    var homeCountry: String = "CN"
    var overrides: [String: String] = [:]
    var interval: Int = 60
    var installed: Bool = false
    var autoStart: Bool = true
    var notifications: Bool = true
    var detectedTZ: String? = nil
    var lastTZ: String? = nil
    var originalSystemTZ: String? = nil
    var originalAutoTZ: Bool? = nil
    var originalEnvTZ: String? = nil
    var lastIP: String? = nil
    var lastCountry: String? = nil
    var lastCity: String? = nil
    var lastCheck: String? = nil
    var lastDaemonCheck: String? = nil
    var lastSource: String? = nil
    var lastDaemonAttempt: String? = nil
    var lastDaemonError: String? = nil

    mutating func recordDaemonAttempt(at stamp: String, failure: SyncFailure? = nil) {
        lastDaemonAttempt = stamp
        lastDaemonError = failure?.summary
        if failure == nil { lastDaemonCheck = stamp }
    }
}

struct Detection {
    var ip: String = "-"
    var country: String = "-"
    var city: String = "-"
    var isp: String = "-"
    var tz: String = "-"
    var source: String = "-"
    var viaProxy: Bool = false
}

enum Store {
    static let supportDir: URL = {
        #if TZSYNC_TESTS
        return URL(fileURLWithPath: ProcessInfo.processInfo.environment["TZSYNC_TEST_DIR"]!, isDirectory: true)
        #else
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("TZSync", isDirectory: true)
        #endif
    }()

    static var configURL: URL { supportDir.appendingPathComponent("config.json") }

    static var logURL: URL {
        #if TZSYNC_TESTS
        let logs = supportDir
        #else
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        #endif
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs.appendingPathComponent("TZSync.log")
    }

    static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.harry.tzsync.agent.plist")
    }

    static var menuAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.harry.tzsync.menu.plist")
    }

    static var menuAgentLogURL: URL {
        supportDir.appendingPathComponent("menu-agent.log")
    }

    private static func readConfig() throws -> Config {
        let data: Data
        do { data = try Data(contentsOf: configURL) }
        catch CocoaError.fileReadNoSuchFile { return Config() }
        var cfg = try JSONDecoder().decode(Config.self, from: data)
        cfg.interval = max(60, cfg.interval)
        return cfg
    }

    static func load() -> Config { (try? readConfig()) ?? Config() }

    // 原子替换会改变 config.json 的 inode，必须锁住独立且稳定的文件。
    fileprivate static func withLock<T>(_ name: String, _ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let path = supportDir.appendingPathComponent(name).path
        let fd = open(path, O_CREAT | O_RDWR | O_EXLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        return try body()
    }

    /// 闭包只修改所需字段。锁内不执行网络或系统命令，不用默认值覆盖损坏的文件。
    @discardableResult
    static func update(_ change: (inout Config) throws -> Void) throws -> Config {
        try withLock("config.lock") {
            var disk = try readConfig()
            try change(&disk)
            disk.interval = max(60, disk.interval)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(disk).write(to: configURL, options: .atomic)
            return disk
        }
    }

    /// 兼容旧设置入口，探测和后台字段只能由相应的同步操作更新。
    static func save(_ cfg: Config) {
        do {
            try update {
                $0.homeTZ = cfg.homeTZ
                $0.homeCountry = cfg.homeCountry
                $0.overrides = cfg.overrides
                $0.interval = cfg.interval
                $0.installed = cfg.installed
                $0.autoStart = cfg.autoStart
                $0.notifications = cfg.notifications
                $0.originalSystemTZ = $0.originalSystemTZ ?? cfg.originalSystemTZ
                $0.originalAutoTZ = $0.originalAutoTZ ?? cfg.originalAutoTZ
                $0.originalEnvTZ = $0.originalEnvTZ ?? cfg.originalEnvTZ
            }
        } catch { log("保存设置失败：\(error.localizedDescription)") }
    }

    static func log(_ message: String) {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: systemTimeZoneIdentifier())
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = Data("[\(fmt.string(from: Date()))] \(message)\n".utf8)
        // daemon 的标准错误已被 LaunchAgent 重定向到同一个日志文件，避免重复写两遍
        if !CommandLine.arguments.contains("--daemon") && !CommandLine.arguments.contains("--save-preferences") {
            FileHandle.standardError.write(line)
        }
        do {
            try withLock("log.lock") {
                let url = logURL
                let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
                guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                defer { try? file.close() }
                // 备份成功后原地截断，保留 launchd 已打开的 stdout/stderr 指向。
                var info = stat()
                if fstat(fd, &info) == 0, info.st_size >= 1_048_576 {
                    do {
                        try Data(contentsOf: url, options: .mappedIfSafe)
                            .write(to: url.appendingPathExtension("1"), options: .atomic)
                        try file.truncate(atOffset: 0)
                    } catch { NSLog("TZSync 日志归档失败：%@", error.localizedDescription) }
                }
                try file.write(contentsOf: line)
            }
        } catch {
            NSLog("TZSync 日志写入失败：%@", error.localizedDescription)
            if CommandLine.arguments.contains("--daemon") { FileHandle.standardError.write(line) }
        }
    }
}

// 监听父目录，原子替换 config.json 后仍有效。修改检查间隔时从上轮结束时间重算。
// 后台处于失败退避时，手动同步成功或系统网络/代理变化会提前唤醒复核，避免卡在最长 10 分钟退避。
final class DaemonWaiter {
    enum WakeReason: Equatable {
        case scheduled
        case manualSync
        case networkChanged
        case uninstalled
    }

    private final class Signal {
        let changed = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var networkEvent: Date?

        var latestNetworkEvent: Date? {
            lock.lock()
            defer { lock.unlock() }
            return networkEvent
        }

        func markConfigChanged() {
            changed.signal()
        }

        func markNetworkChanged(at date: Date = Date()) {
            lock.lock()
            networkEvent = date
            lock.unlock()
            changed.signal()
        }
    }

    private let signal = Signal()
    private let watcher: DispatchSourceFileSystemObject?
    private let networkStore: SCDynamicStore?

    init(observeNetwork: Bool = true) {
        let fd = open(Store.supportDir.path, O_EVTONLY | O_CLOEXEC)
        if fd >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: .write, queue: .global(qos: .utility))
            let sig = signal
            source.setEventHandler { sig.markConfigChanged() }
            source.setCancelHandler { close(fd) }
            watcher = source
            source.resume()
        } else {
            watcher = nil
        }

        if observeNetwork {
            var context = SCDynamicStoreContext(
                version: 0,
                info: Unmanaged.passUnretained(signal).toOpaque(),
                retain: { info in
                    UnsafeRawPointer(Unmanaged<Signal>.fromOpaque(info).retain().toOpaque())
                },
                release: { info in
                    Unmanaged<Signal>.fromOpaque(info).release()
                },
                copyDescription: nil
            )
            let callback: SCDynamicStoreCallBack = { _, _, info in
                guard let info else { return }
                Unmanaged<Signal>.fromOpaque(info).takeUnretainedValue().markNetworkChanged()
            }
            if let store = SCDynamicStoreCreate(nil, "com.harry.tzsync.waiter" as CFString, callback, &context) {
                let keys = [
                    "State:/Network/Global/IPv4",
                    "State:/Network/Global/IPv6",
                    "State:/Network/Global/Proxies",
                ] as CFArray
                if SCDynamicStoreSetNotificationKeys(store, keys, nil),
                   SCDynamicStoreSetDispatchQueue(store, DispatchQueue.global(qos: .utility)) {
                    networkStore = store
                } else {
                    networkStore = nil
                }
            } else {
                networkStore = nil
            }
        } else {
            networkStore = nil
        }
    }

    deinit {
        watcher?.cancel()
        if let networkStore {
            SCDynamicStoreSetDispatchQueue(networkStore, nil)
        }
    }

    func notifyNetworkChanged(at date: Date = Date()) {
        signal.markNetworkChanged(at: date)
    }

    static func delay(interval: Int, probeFailures: Int) -> TimeInterval {
        let base = TimeInterval(max(60, interval))
        return min(max(600, base), base * pow(2, Double(min(max(probeFailures, 0), 4))))
    }

    static func manualRecoveryDetected(in cfg: Config, baselineCheck: String?) -> Bool {
        guard let error = cfg.lastDaemonError, !error.isEmpty,
              let check = cfg.lastCheck else { return false }
        let iso = ISO8601DateFormatter()
        guard let checkDate = iso.date(from: check) else { return false }
        guard let attempt = cfg.lastDaemonAttempt,
              let attemptDate = iso.date(from: attempt) else { return true }
        if checkDate > attemptDate { return true }
        return check != baselineCheck && checkDate >= attemptDate
    }

    @discardableResult
    func wait(after end: Date = Date(), probeFailures: Int) -> WakeReason {
        wait(after: end, probeFailures: probeFailures, afterCheck: Store.load().lastCheck)
    }

    @discardableResult
    func wait(after end: Date = Date(), probeFailures: Int, afterCheck baselineCheck: String?,
              settleDelay: TimeInterval = 3, minRetryGap: TimeInterval = 8) -> WakeReason {
        let startNetworkEvent = signal.latestNetworkEvent
        while true {
            let cfg = Store.load()
            guard cfg.installed else { return .uninstalled }
            if Self.manualRecoveryDetected(in: cfg, baselineCheck: baselineCheck) {
                return .manualSync
            }
            let delay = Self.delay(interval: cfg.interval, probeFailures: probeFailures)
            var target = end.addingTimeInterval(delay)
            var reason: WakeReason = .scheduled
            if let error = cfg.lastDaemonError, !error.isEmpty,
               let eventAt = signal.latestNetworkEvent,
               startNetworkEvent == nil || eventAt > startNetworkEvent! {
                let retryAt = max(end.addingTimeInterval(minRetryGap), eventAt.addingTimeInterval(settleDelay))
                if retryAt < target {
                    target = retryAt
                    reason = .networkChanged
                }
            }
            let remaining = target.timeIntervalSinceNow
            guard remaining > 0 else { return reason }
            // 使用墙钟超时，休眠唤醒后不再补睡休眠期间错过的倒计时。
            // 只有无法注册文件观察时才退回每分钟复查一次配置。
            let slice = watcher == nil ? min(60, remaining) : remaining
            _ = signal.changed.wait(wallTimeout: .now() + slice)
        }
    }
}

// MARK: - 系统命令

@discardableResult
func sh(_ path: String, _ args: [String], timeout: TimeInterval = 20) -> (Int32, String) {
    // daemon 没有 AppKit 的事件循环。每条命令都要在返回前释放 Pipe 和临时对象。
    autoreleasepool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        let writer = pipe.fileHandleForWriting
        defer {
            try? reader.close()
            try? writer.close()
        }
        p.standardOutput = pipe
        p.standardError = pipe

        // 单一读者边运行边排空，避免大输出堵住子进程，也避免异步回调与末次读取抢数据。
        let fd = reader.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return (-1, "pipe: \(String(cString: strerror(errno)))")
        }
        do { try p.run() } catch {
            return (-1, "launch failed: \(error.localizedDescription)")
        }
        try? writer.close()

        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 16384)
        let deadline = DispatchTime.now() + timeout
        while true {
            let running = p.isRunning
            let count = read(fd, &chunk, chunk.count)
            if count > 0 {
                data.append(chunk, count: count)
            } else if count < 0 && errno == EINTR {
                continue
            } else if count < 0 && errno != EAGAIN {
                let detail = String(cString: strerror(errno))
                if p.isRunning { p.terminate() }
                return (-1, "read: \(detail)")
            } else if !running {
                let text = String(decoding: data, as: UTF8.self)
                return (p.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if DispatchTime.now() >= deadline {
                if p.isRunning {
                    p.terminate()
                    usleep(100_000)
                    if p.isRunning { kill(p.processIdentifier, SIGKILL) }
                    p.waitUntilExit()
                }
                return (-2, "timeout")
            }
            if count <= 0 { usleep(5_000) }
        }
    }
}

enum SyncFailure: LocalizedError {
    case probe(String), invalidZone(String), session(String), storage(String)

    var summary: String {
        switch self {
        case .probe: return "出口探测失败"
        case .invalidZone: return "出口时区无效"
        case .session: return "应用时区读写失败"
        case .storage: return "同步记录保存失败"
        }
    }

    var errorDescription: String? {
        switch self {
        case .probe(let reason): return "出口探测失败（\(reason)）"
        case .invalidZone(let tz): return "解析出的时区无效：\(tz)"
        case .session(let reason): return "应用时区同步失败：\(reason)"
        case .storage(let reason): return "同步记录保存失败：\(reason)"
        }
    }
}

struct SessionTZ {
    let run: ([String]) -> (Int32, String)
    static let live = SessionTZ { sh("/bin/launchctl", $0, timeout: 5) }

    func read() throws -> String? {
        let (code, value) = run(["getenv", "TZ"])
        guard code == 0 else {
            throw SyncFailure.session("getenv TZ 返回 \(code) \(value.prefix(160))")
        }
        return value.isEmpty ? nil : value
    }

    /// 只信任 launchd 的当前值，不使用进程继承的 TZ 或上一次同步记录冒充回读。
    @discardableResult
    func apply(_ tz: String, ifMissing: Bool = false) throws -> Bool {
        let current = try read()
        if current == tz || (ifMissing && current != nil) { return false }
        let (code, output) = run(["setenv", "TZ", tz])
        let (verifyCode, actual) = run(["getenv", "TZ"])
        guard verifyCode == 0, actual == tz else {
            let detail = actual.isEmpty ? "未设置" : String(actual.prefix(160))
            throw SyncFailure.session("setenv TZ \(tz) 返回 \(code) \(output.prefix(160))，getenv 返回 \(verifyCode)（\(detail)）")
        }
        return true
    }
}

// MARK: - 引擎

final class Engine {
    static let shared = Engine()

    var config: Config
    private let isDaemon = CommandLine.arguments.contains("--daemon")
    private var lastHeartbeat = Date.distantPast

    private init() {
        config = Store.load()
    }

    func save() {
        Store.save(config)
        reloadConfig()
    }

    func reloadConfig() { config = Store.load() }

    /// 整个命令必须独占，不允许与安装、同步或卸载参数组合。
    func preferencesCommand(_ args: [String]) -> (ok: Bool, message: String) {
        guard args.count == 4, args[0] == "--save-preferences",
              let seconds = Int(args[2]), String(seconds) == args[2],
              args[3] == "0" || args[3] == "1" else {
            return (false, "保存设置需要本地时区、检查秒数和登录自启开关（0 或 1）")
        }
        return savePreferences(home: args[1], interval: seconds, autoStart: args[3] == "1")
    }

    /// 只有原控制窗口可以在首次授权前预填本地时区和间隔。此处永不提权或安装系统助手。
    func savePreferences(home: String, interval: Int, autoStart: Bool,
                         allowPreconfiguration: Bool = false) -> (ok: Bool, message: String) {
        guard validZone(home), (60...3600).contains(interval) else {
            return (false, "请选择有效时区，检查间隔须为 60 到 3600 秒")
        }
        let notEnabled = (false, "请先在 TZSync 中授权并启用同步")
        guard allowPreconfiguration || Store.load().installed else { return notEnabled }
        do {
            // 两个控制入口可能同时保存。登录项操作与设置串行，后台仍可独立写入检测结果。
            return try Store.withLock("preferences.lock") {
                let previous = Store.load()
                guard allowPreconfiguration || previous.installed else { return notEnabled }
                let toggle = previous.installed && previous.autoStart != autoStart
                if toggle && autoStart && !installAgent() {
                    removeAgent()
                    return (false, "无法开启登录项，原设置已保留")
                }
                do {
                    config = try Store.update { disk in
                        guard disk.installed == previous.installed, disk.autoStart == previous.autoStart else {
                            throw POSIXError(.EAGAIN)
                        }
                        disk.homeTZ = home
                        disk.interval = interval
                        if toggle { disk.autoStart = autoStart }
                    }
                } catch {
                    if toggle && autoStart { removeAgent() }
                    throw error
                }
                if toggle {
                    if autoStart {
                        removeLegacyAgent()
                        if !menuAgentRunning() && !installMenuAgent(startNow: true) {
                            Store.log("菜单栏组件启动失败")
                        }
                    } else { removeAgent() }
                }
                Store.log("设置已保存 · \(home) · 每 \(interval) 秒 · 登录自启\(config.autoStart ? "开启" : "关闭")")
                if previous.installed && previous.homeTZ != home {
                    for _ in 0..<15 {
                        if systemTZ() == home { break }
                        Thread.sleep(forTimeInterval: 1)
                    }
                    if systemTZ() != home {
                        Store.log("本地时区已保存，但系统时钟未更新")
                        return (false, "已保存，系统时钟尚未更新，请检查后台助手")
                    }
                }
                return (true, "设置已保存")
            }
        } catch {
            return (false, "设置保存失败，请刷新后重试")
        }
    }

    /// 只把探测结果合并写回磁盘，避免与 GUI 的整包写互相覆盖设置项。
    func saveDetection() {
        do { try commitDetection(config) }
        catch { Store.log("同步记录保存失败：\(error.localizedDescription)") }
    }

    private func commitDetection(_ result: Config) throws {
        config = try Store.update { disk in
            disk.detectedTZ = result.detectedTZ
            disk.lastTZ = result.lastTZ
            disk.lastIP = result.lastIP
            disk.lastCountry = result.lastCountry
            disk.lastCity = result.lastCity
            disk.lastSource = result.lastSource
            disk.lastCheck = result.lastCheck
            if isDaemon, let stamp = result.lastCheck { disk.recordDaemonAttempt(at: stamp) }
        }
    }

    // ---- 时区读取 ----

    func systemTZ() -> String { systemTimeZoneIdentifier() }

    func envTZ() -> String? {
        try? SessionTZ.live.read()
    }

    func clearEnvTZ() {
        _ = sh("/bin/launchctl", ["unsetenv", "TZ"])
    }

    func autoTZEnabled() -> Bool {
        let (code, out) = sh("/usr/bin/defaults", ["read", "/Library/Preferences/com.apple.timezone.auto", "Active"])
        return code == 0 && (out == "1" || out.lowercased() == "true")
    }

    func validZone(_ tz: String) -> Bool {
        guard !tz.isEmpty, tz.range(of: "^[A-Za-z0-9_+\\-]+(/[A-Za-z0-9_+\\-]+)*$", options: .regularExpression) != nil else {
            return false
        }
        var isDir: ObjCBool = false
        let path = "/usr/share/zoneinfo/" + tz
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }
        return TimeZone(identifier: tz) != nil
    }

    /// 出口 IP -> 时区。仅使用 https 源，避免 ATS 例外。
    func detect() -> Detection? {
        probeLock.lock()
        defer { probeLock.unlock() }
        let providers: [(String, String, (([String: Any]) -> Detection?))] = [
            // 所有域名由 Clash 增强规则送入 Codex 同一代理组；优先使用实测更稳定且不易限流的源。
            ("ip.sb", "https://api.ip.sb/geoip", parseIpsb),
            ("ipwho.is", "https://ipwho.is/", parseIpwho),
            ("geojs.io", "https://get.geojs.io/v1/ip/geo.json", parseGeojs),
            ("ipapi.co", "https://ipapi.co/json/", parseIpapiCo),
            ("ipwhois.app", "https://ipwhois.app/json/", parseIpwhoisApp),
            ("ipinfo.io", "https://ipinfo.io/json", parseIpinfo),
        ]
        var reasons: [String] = []
        // 单次探测有总预算，避免六个源依次超时跨过下个周期。
        let deadline = ProcessInfo.processInfo.systemUptime + 24
        for (name, url, parser) in providers {
            if isCoolingDown(name) { continue }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0.1 else { reasons.append("探测超时"); break }
            let (status, obj) = fetchJSON(url, timeout: min(12, remaining))
            if status == 429 || status == 403 {
                recordCooldown(name, rateLimited: true)   // 限流/封禁：冷却 15 分钟
                reasons.append("\(name):限流")
                continue
            }
            guard status == 200, let obj, let d = parser(obj), validZone(d.tz) || config.overrides[d.country] != nil else {
                recordCooldown(name, rateLimited: false)
                reasons.append("\(name):\(status == 200 ? "数据无效" : String(status))")
                continue
            }
            var det = d
            det.source = name
            if let override = config.overrides[det.country] {
                det.tz = override
                det.source = "\(name)+override"
            }
            lastDetectError = ""
            return det
        }
        lastDetectError = reasons.isEmpty ? "全部源冷却中" : reasons.joined(separator: " ")
        return nil
    }

    private struct CooldownEntry {
        let until: Date
        let rateLimited: Bool
    }

    private let probeLock = NSLock()
    private var cooldown: [String: CooldownEntry] = [:]
    private(set) var lastDetectError: String = ""

    func recordCooldown(_ name: String, rateLimited: Bool, now: Date = Date()) {
        cooldown[name] = CooldownEntry(until: now.addingTimeInterval(rateLimited ? 900 : 120), rateLimited: rateLimited)
    }

    func isCoolingDown(_ name: String, at now: Date = Date()) -> Bool {
        guard let entry = cooldown[name] else { return false }
        return entry.until > now
    }

    /// 手动同步成功或网络切换提前唤醒后台时，清除临时故障冷却，但保留 429/403 限流冷却。
    func clearTransientCooldowns() {
        probeLock.lock()
        cooldown = cooldown.filter { $0.value.rateLimited }
        probeLock.unlock()
    }

    private func fetchJSON(_ urlString: String, timeout: TimeInterval) -> (Int, [String: Any]?) {
        guard let url = URL(string: urlString) else { return (-1, nil) }
        // 常驻 URLSession 会复用经过 Clash 的旧 CONNECT 隧道；即使切换了节点，
        // 探测仍可能得到旧国家。每次用独立会话，并在返回后明确销毁连接池。
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = min(8, timeout)
        cfg.timeoutIntervalForResource = timeout
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        let probeSession = URLSession(configuration: cfg)
        defer { probeSession.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        request.setValue("TZSync/\(version) (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("close", forHTTPHeaderField: "Connection")

        let sem = DispatchSemaphore(value: 0)
        var result: [String: Any]?
        var status = -1
        let task = probeSession.dataTask(with: request) { data, response, error in
            status = (error as NSError?)?.code ?? (response as? HTTPURLResponse)?.statusCode ?? -1
            if let data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                result = obj
            }
            sem.signal()
        }
        task.resume()
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            task.cancel()
            // 取消后 completion 仍可执行，不能与它并发读取共享变量。
            return (NSURLErrorTimedOut, nil)
        }
        return (status, result)
    }

    private func parseIpwho(_ j: [String: Any]) -> Detection? {
        guard (j["success"] as? Bool) == true else { return nil }
        let tz = (j["timezone"] as? [String: Any])?["id"] as? String
        guard let country = j["country_code"] as? String else { return nil }
        return Detection(ip: j["ip"] as? String ?? "-",
                         country: country,
                         city: j["city"] as? String ?? "-",
                         isp: (j["connection"] as? [String: Any])?["isp"] as? String ?? "-",
                         tz: tz ?? zoneFromCountry(country) ?? "-")
    }

    private func parseIpapiCo(_ j: [String: Any]) -> Detection? {
        if j["error"] as? Bool == true { return nil }
        guard let country = j["country_code"] as? String else { return nil }
        let tz = j["timezone"] as? String
        return Detection(ip: j["ip"] as? String ?? "-",
                         country: country,
                         city: j["city"] as? String ?? "-",
                         isp: j["org"] as? String ?? "-",
                         tz: tz ?? zoneFromCountry(country) ?? "-")
    }

    private func parseIpinfo(_ j: [String: Any]) -> Detection? {
        guard let ip = j["ip"] as? String else { return nil }
        let country = j["country"] as? String ?? "-"
        let tz = j["timezone"] as? String
        return Detection(ip: ip,
                         country: country,
                         city: j["city"] as? String ?? "-",
                         isp: j["org"] as? String ?? "-",
                         tz: tz ?? zoneFromCountry(country) ?? "-")
    }

    private func parseGeojs(_ j: [String: Any]) -> Detection? {
        guard let ip = j["ip"] as? String else { return nil }
        let cc = j["country_code"] as? String ?? "-"
        let tz = j["timezone"] as? String
        return Detection(ip: ip, country: cc,
                         city: j["city"] as? String ?? "-",
                         isp: j["organization"] as? String ?? "-",
                         tz: tz ?? zoneFromCountry(cc) ?? "-")
    }

    private func parseIpsb(_ j: [String: Any]) -> Detection? {
        guard let ip = j["ip"] as? String else { return nil }
        let cc = j["country_code"] as? String ?? "-"
        let tz = j["timezone"] as? String
        return Detection(ip: ip, country: cc,
                         city: j["city"] as? String ?? "-",
                         isp: j["organization"] as? String ?? "-",
                         tz: tz ?? zoneFromCountry(cc) ?? "-")
    }

    private func parseIpwhoisApp(_ j: [String: Any]) -> Detection? {
        guard (j["success"] as? Bool) != false, let ip = j["ip"] as? String else { return nil }
        let cc = j["country_code"] as? String ?? "-"
        let tz = j["timezone"] as? String
        return Detection(ip: ip, country: cc,
                         city: j["city"] as? String ?? "-",
                         isp: j["asn"] as? String ?? "-",
                         tz: tz ?? zoneFromCountry(cc) ?? "-")
    }

    func zoneFromCountry(_ cc: String) -> String? {
        guard let text = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) else { return nil }
        var found: [String] = []
        for line in text.split(separator: "\n") {
            if line.hasPrefix("#") || line.isEmpty { continue }
            let parts = line.split(separator: "\t")
            if parts.count >= 3, parts[0] == cc {
                found.append(String(parts[2]))
            }
        }
        let preferred: [String: String] = [
            "US": "America/New_York", "CN": "Asia/Shanghai", "RU": "Europe/Moscow",
            "AU": "Australia/Sydney", "BR": "America/Sao_Paulo", "CA": "America/Toronto",
        ]
        if let p = preferred[cc], found.contains(p) { return p }
        return found.first
    }

    // ---- 特权引导 ----

    /// 一次管理员授权：安装 root 助手（之后所有特权操作由它代做），并立即校正一次。
    func runPrivilegedSetup() -> (Bool, String) {
        guard validZone(config.homeTZ) else {
            return (false, "本地时区无效：\(config.homeTZ)")
        }
        guard Bundle.main.bundlePath.hasPrefix("/Applications") else {
            return (false, "请先把 TZSync 安装到 /Applications 再授权")
        }
        guard let exe = Bundle.main.executablePath else { return (false, "找不到可执行文件") }
        let tz = config.homeTZ
        let support = Store.supportDir.path
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>\(RootHelper.label)</string>
        <key>ProgramArguments</key><array>
        <string>\(RootHelper.installPath)</string>
        <string>--root-helper</string>
        <string>\(support)</string>
        </array>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><true/>
        <key>StandardOutPath</key><string>/var/log/tzsync-helper.log</string>
        <key>StandardErrorPath</key><string>/var/log/tzsync-helper.log</string>
        </dict></plist>
        """

        let script = """
        /bin/mkdir -p /Library/PrivilegedHelperTools
        /bin/cp '\(exe)' '\(RootHelper.installPath)'
        /usr/sbin/chown root:wheel '\(RootHelper.installPath)'
        /bin/chmod 755 '\(RootHelper.installPath)'
        /bin/cat > '\(RootHelper.plistPath)' <<'TZSYNC_PLIST'
        \(plist)
        TZSYNC_PLIST
        /usr/sbin/chown root:wheel '\(RootHelper.plistPath)'
        /bin/chmod 644 '\(RootHelper.plistPath)'
        /bin/launchctl bootout system/\(RootHelper.label) 2>/dev/null
        /bin/launchctl bootstrap system '\(RootHelper.plistPath)' 2>&1
        /usr/bin/defaults write /Library/Preferences/com.apple.timezone.auto Active -bool false
        /usr/bin/killall timed >/dev/null 2>&1
        /bin/sleep 1
        /usr/sbin/systemsetup -settimezone '\(tz)' 2>&1
        /bin/sleep 1
        echo "__TZ__$(/usr/bin/readlink /etc/localtime)"
        echo "__HELPER__$(/bin/launchctl print system/\(RootHelper.label) 2>/dev/null | /usr/bin/grep -c 'state = running')"
        """

        var buffer = [CChar](repeating: 0, count: 16384)
        let rc = script.withCString { run_privileged($0, &buffer, UInt(buffer.count)) }
        let output = String(cString: buffer)

        if rc == -60006 { return (false, "已取消授权（未做任何修改）") }

        if rc == 0, clockIsCorrect(tz), RootHelper.isInstalled() {
            return (true, "root 助手已安装，后续同步不再需要密码")
        }

        // 机制不可用：回退一次 AppleScript（取消已在上面返回）
        let apple = "do shell script \"\(script.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        _ = sh("/usr/bin/osascript", ["-e", apple], timeout: 240)
        if clockIsCorrect(tz), RootHelper.isInstalled() {
            return (true, "已通过回退方式完成")
        }
        return (false, output.isEmpty ? "系统层设置未生效" : output)
    }

    /// 回读校验：系统时区与 auto-tz 都必须符合预期。
    func clockIsCorrect(_ tz: String) -> Bool {
        systemTZ() == tz && !autoTZEnabled()
    }

    // ---- 登录自启 ----

    func installAgent() -> Bool {
        // 直接跑在 DMG 里时不能装登录项，否则重启后指向已卸载的卷
        let bundlePath = Bundle.main.bundlePath
        if bundlePath.hasPrefix("/Volumes/") || bundlePath.contains("/AppTranslocation/") {
            Store.log("拒绝安装登录项：App 仍在 DMG/临时路径中，请先拖到 /Applications")
            return false
        }
        guard let exe = Bundle.main.executablePath else { return false }
        let plist: [String: Any] = [
            "Label": "com.harry.tzsync.agent",
            "ProgramArguments": [exe, "--daemon"],
            "RunAtLoad": true,
            // 即使进程意外干净退出也要拉起；卸载时 removeAgent 会先 bootout，不会循环重启。
            "KeepAlive": true,
            "ThrottleInterval": 10,
            "ProcessType": "Background",
            "StandardOutPath": Store.logURL.path,
            "StandardErrorPath": Store.logURL.path,
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else {
            return false
        }
        try? FileManager.default.createDirectory(at: Store.agentURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        do {
            try data.write(to: Store.agentURL, options: .atomic)
        } catch {
            return false
        }
        let uid = getuid()
        _ = sh("/bin/launchctl", ["bootout", "gui/\(uid)", Store.agentURL.path])
        let (code, _) = sh("/bin/launchctl", ["bootstrap", "gui/\(uid)", Store.agentURL.path])
        let menuOK = installMenuAgent()
        return code == 0 && menuOK
    }

    /// 菜单栏使用独立登录项，避免只启动 --daemon 而没有可见入口。
    /// 普通安装只写登录项，保留当前 GUI；需要立即恢复时才由 CLI 请求 startNow。
    func installMenuAgent(startNow: Bool = false) -> Bool {
        let bundlePath = Bundle.main.bundlePath
        if bundlePath.hasPrefix("/Volumes/") || bundlePath.contains("/AppTranslocation/") {
            return false
        }
        guard let helperURL = Bundle.main.url(forResource: "TZSyncMenu", withExtension: "app"),
              let helperBundle = Bundle(url: helperURL),
              let exe = helperBundle.executablePath else { return false }
        let plist: [String: Any] = [
            "Label": "com.harry.tzsync.menu",
            "ProgramArguments": [exe],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": 10,
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Background",
            "StandardOutPath": Store.menuAgentLogURL.path,
            "StandardErrorPath": Store.menuAgentLogURL.path,
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else {
            return false
        }
        do {
            try FileManager.default.createDirectory(at: Store.menuAgentURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: Store.supportDir,
                                                    withIntermediateDirectories: true)
            try data.write(to: Store.menuAgentURL, options: .atomic)
        } catch {
            return false
        }
        guard startNow else { return true }
        let uid = getuid()
        _ = sh("/bin/launchctl", ["bootout", "gui/\(uid)/com.harry.tzsync.menu"])
        let (code, _) = sh("/bin/launchctl", ["bootstrap", "gui/\(uid)", Store.menuAgentURL.path])
        return code == 0
    }

    func menuAgentInstalled() -> Bool {
        FileManager.default.fileExists(atPath: Store.menuAgentURL.path)
    }

    func menuAgentRunning() -> Bool {
        let (code, out) = sh("/bin/launchctl",
                             ["print", "gui/\(getuid())/com.harry.tzsync.menu"],
                             timeout: 5)
        return code == 0 && out.contains("state = running")
    }

    /// 迁移：移除旧的 Python 版 tzsync agent，避免两个 agent 同时改 TZ。
    func removeLegacyAgent() {
        let legacy = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.tzsync.agent.plist")
        guard FileManager.default.fileExists(atPath: legacy.path) else { return }
        _ = sh("/bin/launchctl", ["bootout", "gui/\(getuid())", legacy.path])
        try? FileManager.default.removeItem(at: legacy)
        Store.log("已移除旧版 tzsync agent（避免重复设置）")
    }

    func removeAgent() {
        let uid = getuid()
        _ = sh("/bin/launchctl", ["bootout", "gui/\(uid)", Store.agentURL.path])
        try? FileManager.default.removeItem(at: Store.agentURL)

        // 菜单组件是独立进程，可安全停止；主控制窗口继续完成设置保存或卸载。
        _ = sh("/bin/launchctl", ["bootout", "gui/\(uid)/com.harry.tzsync.menu"])
        try? FileManager.default.removeItem(at: Store.menuAgentURL)
    }

    func agentInstalled() -> Bool {
        FileManager.default.fileExists(atPath: Store.agentURL.path)
    }

    func agentRunning() -> Bool {
        let (code, out) = sh("/bin/launchctl",
                             ["print", "gui/\(getuid())/com.harry.tzsync.agent"],
                             timeout: 5)
        return code == 0 && out.contains("state = running")
    }

    /// 首次启用前记录原始状态，供卸载还原。
    func captureOriginals() {
        let sys = systemTZ(), auto = autoTZEnabled(), env = envTZ()
        do {
            config = try Store.update {
                // 首次记录的 TZ 可能就是空，重试时不能把已同步的值当成原值。
                if $0.originalSystemTZ == nil {
                    $0.originalSystemTZ = sys
                    $0.originalEnvTZ = $0.originalEnvTZ ?? env
                }
                $0.originalAutoTZ = $0.originalAutoTZ ?? auto
            }
        } catch { Store.log("保存原始时区失败：\(error.localizedDescription)") }
    }

    /// 只探测并记录，不改变任何时区（用于首启展示）。
    @discardableResult
    func preview() -> Detection? {
        guard let det = detect() else { return nil }
        // 预览只合并出口展示字段，不能用 GUI 启动时的旧整包配置覆盖 daemon 的最新状态。
        do {
            config = try Store.update { disk in
                guard !disk.installed else { return }
                disk.lastIP = det.ip
                disk.lastCountry = det.country
                disk.lastCity = det.city
                disk.detectedTZ = det.tz
            }
        } catch { Store.log("预览记录保存失败：\(error.localizedDescription)") }
        return det
    }

    // ---- 一次同步 ----

    @discardableResult
    func syncOnce(notify: Bool = false) -> Result<Detection, SyncFailure> {
        // 菜单、控制窗口、后台是独立进程。同步按顺序执行，网络期间不占配置锁。
        do {
            return try Store.withLock("sync.lock") {
                reloadConfig()
                return performSync(notify: notify)
            }
        } catch {
            let failure = SyncFailure.storage(error.localizedDescription)
            Store.log(failure.localizedDescription)
            return .failure(failure)
        }
    }

    private func performSync(notify: Bool) -> Result<Detection, SyncFailure> {
        func failed(_ error: SyncFailure) -> Result<Detection, SyncFailure> {
            if isDaemon {
                let stamp = ISO8601DateFormatter().string(from: Date())
                do { config = try Store.update { $0.recordDaemonAttempt(at: stamp, failure: error) } }
                catch { Store.log("后台状态保存失败：\(error.localizedDescription)") }
            }
            Store.log((isDaemon ? "后台" : "") + error.localizedDescription)
            return .failure(error)
        }
        guard let det = detect() else {
            return failed(.probe(lastDetectError))
        }
        let tz = det.tz
        guard validZone(tz) else {
            return failed(.invalidZone(tz))
        }
        let changed = tz != config.lastTZ
        let wrote: Bool
        do {
            wrote = try SessionTZ.live.apply(tz)
        } catch let failure as SyncFailure {
            return failed(failure)
        } catch {
            return failed(.session(error.localizedDescription))
        }

        let recovered = isDaemon && config.lastDaemonError != nil
        let now = Date()
        var result = config
        result.detectedTZ = tz
        result.lastTZ = tz
        result.lastIP = det.ip
        result.lastCountry = det.country
        result.lastCity = det.city
        result.lastSource = det.source
        result.lastCheck = ISO8601DateFormatter().string(from: now)
        do { try commitDetection(result) }
        catch { return failed(.storage(error.localizedDescription)) }

        // 每轮都保存真实状态，正常且未变化时仅每半小时写一条后台日志。
        if !isDaemon || changed || wrote || recovered || now.timeIntervalSince(lastHeartbeat) >= 1800 {
            let source = isDaemon ? (recovered ? "后台已恢复，" : "后台") : "同步"
            let action = wrote ? "已写入并核对" : "已核对"
            Store.log("\(source)\(action) \(tz) · \(det.ip) (\(det.country)/\(det.city)) [\(det.source)]")
            lastHeartbeat = now
        }
        if changed && notify && config.notifications {
            Notifier.post(title: "时区已切换", body: "\(det.country) · \(det.city) → \(tz)")
        }
        return .success(det)
    }

    /// 卸载还原：停 agent、恢复 TZ、恢复自动时区与系统时区（若有原值），并逐项校验。
    @discardableResult
    func uninstall(restoreAutoTZ: Bool) -> (Bool, String) {
        var problems: [String] = []
        // 确认系统还原已获授权后再移除用户登录项。取消时保留现有同步配置。
        let origAuto = config.originalAutoTZ ?? true
        let origSys = config.originalSystemTZ ?? config.homeTZ

        if restoreAutoTZ && !validZone(origSys) {
            return (false, "原系统时区无效，未卸载")
        } else if restoreAutoTZ {
            let script = """
            /bin/launchctl bootout system/\(RootHelper.label) 2>/dev/null
            /bin/rm -f '\(RootHelper.plistPath)' '\(RootHelper.installPath)'
            /usr/bin/defaults write /Library/Preferences/com.apple.timezone.auto Active -bool \(origAuto ? "true" : "false")
            /usr/bin/killall timed >/dev/null 2>&1
            /bin/sleep 1
            /usr/sbin/systemsetup -settimezone '\(origSys)' 2>&1
            echo "__TZ__$(/usr/bin/readlink /etc/localtime)"
            """
            var buffer = [CChar](repeating: 0, count: 4096)
            let rc = script.withCString { run_privileged($0, &buffer, UInt(buffer.count)) }
            if rc == -2 || rc == -60006 {
                return (false, "已取消授权，原设置已保留")
            } else if rc != 0 {
                return (false, "执行系统还原失败（\(rc)），请重试")
            } else {
                if RootHelper.isInstalled() || RootHelper.isRunning() { problems.append("时钟助手未完全移除") }
                if autoTZEnabled() != origAuto { problems.append("自动时区开关未还原") }
                if systemTZ() != origSys { problems.append("系统时区未还原为 \(origSys)") }
            }
        }

        removeAgent()
        removeLegacyAgent()

        if agentInstalled() || menuAgentInstalled() || agentRunning() || menuAgentRunning() {
            problems.append("后台登录项未完全移除")
        }
        if let origEnv = config.originalEnvTZ, !origEnv.isEmpty {
            _ = try? SessionTZ.live.apply(origEnv)
        } else {
            clearEnvTZ()
        }

        do {
            if try SessionTZ.live.read() != config.originalEnvTZ { problems.append("TZ 环境变量未完全还原") }
        } catch { problems.append("无法核对还原后的应用时区") }

        do {
            config = try Store.update { $0.installed = false; $0.autoStart = false }
        } catch { problems.append("保存卸载状态失败：\(error.localizedDescription)") }
        Store.log(problems.isEmpty ? "卸载完成，时区已核对" : "卸载未完成：\(problems.joined(separator: "、"))")
        if problems.isEmpty { return (true, "已还原") }
        return (false, problems.joined(separator: "；"))
    }
}

// MARK: - root 助手（装一次，之后免密）

enum RootHelper {
    static let installPath = "/Library/PrivilegedHelperTools/com.harry.tzsync.helper"
    static let plistPath = "/Library/LaunchDaemons/com.harry.tzsync.helper.plist"
    static let label = "com.harry.tzsync.helper"

    static func isInstalled() -> Bool {
        FileManager.default.fileExists(atPath: installPath) &&
        FileManager.default.fileExists(atPath: plistPath)
    }

    static func isRunning() -> Bool {
        let (code, out) = sh("/bin/launchctl", ["print", "system/\(label)"], timeout: 5)
        return code == 0 && out.contains("state = running")
    }

    /// 由 LaunchDaemon 以 root 调用：读用户配置，维持「自动时区关闭 + 系统时区 = homeTZ」。
    static func run(configDir: String) {
        Store.log("root helper 启动 dir=\(configDir)")
        let configURL = URL(fileURLWithPath: configDir).appendingPathComponent("config.json")
        var lastNote = ""
        while true {
            if let data = try? Data(contentsOf: configURL),
               let cfg = try? JSONDecoder().decode(Config.self, from: data),
               cfg.installed,
               (try? FileManager.default.attributesOfItem(atPath: "/usr/share/zoneinfo/" + cfg.homeTZ)) != nil,
               TimeZone(identifier: cfg.homeTZ) != nil {

                if autoTZOn() {
                    _ = sh("/usr/bin/defaults", ["write", "/Library/Preferences/com.apple.timezone.auto", "Active", "-bool", "false"])
                    _ = sh("/usr/bin/killall", ["timed"])
                    note("已关闭自动时区", &lastNote)
                }
                if systemTimeZoneIdentifier() != cfg.homeTZ {
                    let (code, out) = sh("/usr/sbin/systemsetup", ["-settimezone", cfg.homeTZ], timeout: 60)
                    note("设置系统时区 \(cfg.homeTZ) rc=\(code) \(out.prefix(60))", &lastNote)
                }
            }
            Thread.sleep(forTimeInterval: 5)
        }
    }

    private static func autoTZOn() -> Bool {
        let (code, out) = sh("/usr/bin/defaults", ["read", "/Library/Preferences/com.apple.timezone.auto", "Active"], timeout: 5)
        return code == 0 && (out == "1" || out.lowercased() == "true")
    }

    private static func note(_ msg: String, _ last: inout String) {
        if msg != last { Store.log("helper: " + msg); last = msg }
    }
}

// MARK: - 通知

enum Notifier {
    static func requestPermission(completion: ((Bool) -> Void)? = nil) {
        guard #available(macOS 10.14, *) else { completion?(false); return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            Store.log("通知授权：\(granted) \(error?.localizedDescription ?? "")")
            DispatchQueue.main.async { completion?(granted) }
        }
    }

    static func post(title: String, body: String) {
        guard #available(macOS 10.14, *) else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { Store.log("通知发送失败：\(error.localizedDescription)") }
        }
    }
}
