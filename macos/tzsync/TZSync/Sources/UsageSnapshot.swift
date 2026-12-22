import AppKit

// Both apps and the status item read the collector's last atomic snapshot.
// Neither timezone changes nor the process TZ are allowed to move the usage day.
struct UsageSnapshot {
    struct Day: Identifiable {
        var id: String
        var tokens: Int
    }
    private struct Source: Decodable {
        struct Record: Decodable { let date: String; let models: [String:Int] }
        struct Metadata: Decodable {
            let refreshedAt: String?
            let timezone: String?
        }
        let daily: [Record]
        let metadata: Metadata?
    }
    struct Status: Decodable {
        let state: String
        let startedAt: Double?
    }
    static let appURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/TokenMenu.app")
    static var available: Bool { Bundle(url: appURL)?.bundleIdentifier == "local.token-menu" }
    static var integrated: Bool {
        guard available, let version = Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return false }
        return version.compare("7.1", options: .numeric) != .orderedAscending
    }
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TokenMenu")
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }
    static func format(_ n: Int) -> String {
        if n >= 1_000_000_000 { return String(format: "%.2fB", Double(n)/1e9) }
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n)/1e6) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n)/1e3) }
        return String(n)
    }
    let days: [Day]
    let activeMonth, activeAll: Int
    let month, total: Int
    var today: Int { days.last?.tokens ?? 0 }
    let updated: String
    let refreshing, failed, stale: Bool
    var status: String {
        if refreshing { return "刷新中" }
        if failed { return "刷新失败 · 保留上次数据" }
        if stale { return "数据待更新" }
        return updated + " 更新"
    }
    static func load(from root: URL = directory, now: Date = Date()) -> Self? {
        guard let raw = try? String(contentsOf: root.appendingPathComponent("data.js"), encoding: .utf8),
              raw.hasPrefix("window.TOKEN_DATA=") else { return nil }
        var payload = raw.dropFirst("window.TOKEN_DATA=".count).trimmingCharacters(in: .whitespacesAndNewlines)
        if payload.hasSuffix(";") { payload.removeLast() }
        let status = try? Data(contentsOf: root.appendingPathComponent("usage-refresh-status.json"))
        return parse(Data(payload.utf8), status: status, now: now)
    }
    static func parse(_ data: Data, status: Data?, now: Date = Date()) -> Self? {
        guard let source = try? JSONDecoder().decode(Source.self, from: data),
              (source.metadata?.timezone ?? "Asia/Shanghai") == "Asia/Shanghai",
              !source.daily.isEmpty || source.metadata?.refreshedAt != nil else { return nil }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.calendar = calendar
        fmt.timeZone = calendar.timeZone
        fmt.dateFormat = "yyyy-MM-dd"
        let today = fmt.string(from: now)
        let prefix = today.prefix(7)
        var daily = [String:Int]()
        var total = 0, month = 0
        for row in source.daily {
            guard daily[row.date] == nil else { return nil }
            var n = 0
            for count in row.models.values {
                guard count >= 0, count <= Int.max - total else { return nil }
                total += count
                n += count
            }
            daily[row.date] = n
            if row.date.hasPrefix(prefix) && row.date <= today { month += n }
        }
        let days = (-13...0).map { offset -> Day in
            let date = fmt.string(from: calendar.date(byAdding: .day, value: offset, to: now)!)
            return Day(id: date, tokens: daily[date] ?? 0)
        }
        let active = daily.filter { $0.value > 0 && $0.key <= today }
        let monthCount = active.keys.filter { $0.hasPrefix(prefix) }.count
        let state = status.flatMap { try? JSONDecoder().decode(Status.self, from: $0) }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = source.metadata?.refreshedAt.flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        fmt.dateFormat = stamp.map { calendar.isDate($0, inSameDayAs: now) } == true ? "HH:mm" : "MM-dd HH:mm"
        let refreshing = state?.state == "refreshing" && now.timeIntervalSince1970 - (state?.startedAt ?? 0) < 240
        return Self(days: days, activeMonth: monthCount, activeAll: active.count, month: month, total: total, updated: stamp.map(fmt.string) ?? "—",
                    refreshing: refreshing, failed: state?.state == "failed" || (state?.state == "refreshing" && !refreshing),
                    stale: now.timeIntervalSince(stamp ?? .distantPast) > 660)
    }
}
