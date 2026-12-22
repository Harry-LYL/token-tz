import Foundation

// A single validated summary of the chart's current selection drives the native metrics.
// An unavailable previous period is distinct from a period with zero usage.
struct Selection: Decodable, Equatable {
    let rangeLabel: String
    let total, span, used: Int
    let previous: Int?
    let from, to: String

    static func parse(_ action: String) -> Selection? {
        let prefix = "summary:"
        guard action.hasPrefix(prefix), action.utf8.count <= 2048,
              let result = try? JSONDecoder().decode(Self.self, from: Data(action.dropFirst(prefix.count).utf8)),
              (0...999_999).contains(result.span), (0...result.span).contains(result.used),
              result.total >= 0, (result.previous ?? 0) >= 0,
              result.rangeLabel.count <= 20, result.from.count <= 10, result.to.count <= 10
        else { return nil }
        return result
    }
    var title: String {
        if rangeLabel == "全部" { return "历史总量" }
        if rangeLabel == "所选区间" || rangeLabel.isEmpty { return "所选用量" }
        return rangeLabel + "用量"
    }
    var comparison: String {
        guard let previous, previous > 0 else { return span == 1 ? from : "共 \(span) 个自然日" }
        let ratio = (Double(total) / Double(previous) - 1) * 100
        let label = span == 1 ? "较上日" : "较前 \(span) 天"
        if abs(ratio) < 0.05 { return label + " 持平" }
        let amount = ratio > 9999 ? ">9999%" : String(format: "%.1f%%", abs(ratio))
        return label + (ratio > 0 ? "  ↑ " : "  ↓ ") + amount
    }
    var secondary: Int? {
        if span == 1 { return previous }
        guard span > 0 else { return nil }
        return Int((Double(total) / Double(span)).rounded())
    }
    var secondaryLabel: String { span == 1 ? "前一日用量" : "日均用量" }
    var secondaryCaption: String {
        if span != 1 { return "活跃 \(used) 天" }
        if previous == nil { return "暂无对照" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        fmt.dateFormat = "yyyy-MM-dd"
        guard let date = fmt.date(from: from) else { return "上海时间" }
        fmt.dateFormat = "M 月 d 日"
        return fmt.string(from: date.addingTimeInterval(-86400))
    }
}
