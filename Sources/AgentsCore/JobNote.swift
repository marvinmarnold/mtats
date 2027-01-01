// SPDX-License-Identifier: MIT
// What a stopped background session waits for. The file is Claude Code's own and not documented, so this is best
// effort: three fields are decoded, and nothing is stored or logged.
import Foundation

public struct JobNote: Equatable, Sendable {
    /// One short line.
    public var needs: String?
    public var updated: Date?
    static let fileCap = 65536

    public static func read(job: String, folder: URL = Subtasks.claudeFolder().appendingPathComponent("jobs")) -> JobNote? {
        struct File: Decodable { var needs, detail, updatedAt: String? }
        let url = folder.appendingPathComponent(job + "/state.json")
        guard isPlainID(job), let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true,
              v.fileSize ?? .max <= fileCap, let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        let line = cleanText(file.needs ?? file.detail ?? "")
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return JobNote(needs: line.isEmpty ? nil : line.count > 80 ? String(line.prefix(79)) + "…" : line,
                       updated: file.updatedAt.flatMap { dates.date(from: $0) })
    }
}

/// Whether the mtats mod says in `agents/live/<id>` that a session can be closed: read, never worked out here. Only a fresh, exact "Safe to close" counts; `at` is when the file was written, in milliseconds.
public enum CloseVerdict {
    public static func isSafe(_ id: String, folder: URL = WeeklyLimit.folder.appendingPathComponent("live"), now: Date) -> Bool {
        struct File: Decodable { struct Close: Decodable { var verdict: String? }; var at: Double?; var close: Close? }
        let url = folder.appendingPathComponent(id)
        guard isPlainID(id), let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true, v.fileSize ?? .max <= 4096,
              let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data), let at = file.at else { return false }
        return file.close?.verdict == "Safe to close" && abs(now.timeIntervalSince1970 - at / 1000) <= 150
    }
}
