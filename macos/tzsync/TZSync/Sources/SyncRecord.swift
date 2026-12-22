import Foundation

struct SyncRecord: Identifiable {
    let id: Int
    let timestamp: String
    let message: String
    let issue: Bool
    var line: String { timestamp.isEmpty ? message : "[\(timestamp)] \(message)" }

    init(id: Int, line: Substring) {
        self.id = id
        if line.first == "[", line.dropFirst().prefix(20).last == "]" {
            timestamp = String(line.dropFirst().prefix(19))
            message = String(line.dropFirst(21)).trimmingCharacters(in: .whitespaces)
        } else {
            timestamp = ""
            message = String(line)
        }
        issue = ["失败","异常","无效","超时","未运行","无法","未完成","拒绝","error:"].contains { line.localizedCaseInsensitiveContains($0) }
    }

    static func latest(logURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/TZSync.log")) -> [SyncRecord] {
        guard let file = try? FileHandle(forReadingFrom: logURL) else { return [] }
        defer { try? file.close() }
        do {
            let end = try file.seekToEnd()
            let start = end - min(end, 65536)
            try file.seek(toOffset: start)
            let data = try file.read(upToCount: 65536) ?? Data()
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
            return lines.dropFirst(start > 0 ? 1 : 0).suffix(200).reversed().enumerated()
                .map { SyncRecord(id: $0.offset, line: $0.element) }
        } catch { return [] }
    }
}
