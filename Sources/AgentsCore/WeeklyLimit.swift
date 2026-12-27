// SPDX-License-Identifier: MIT
// The weekly percent, from the small files the status line helper keeps, one for each session.
import Foundation

public enum WeeklyLimit: Equatable, Sendable {
    /// No file has ever held a percent.
    case notSetUp
    /// The last one seen is of a week that has ended.
    case stale
    case at(percent: Double, resets: Date)

    public static var folder: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/mtats/agents") }

    public static func read(folder: URL = folder, now: Date) -> WeeklyLimit {
        struct File: Decodable {
            struct Reading: Decodable { var at: Double; var weeklyPercent, resetsAt: Double? }
            var reading: Reading
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let seen = names.filter { $0.hasSuffix(".json") }.compactMap {
            (try? Data(contentsOf: folder.appendingPathComponent($0))).flatMap { try? JSONDecoder().decode(File.self, from: $0) }?.reading
        }.filter { $0.weeklyPercent != nil && $0.resetsAt != nil }
        guard !seen.isEmpty else { return .notSetUp }
        guard let newest = seen.filter({ $0.resetsAt! > now.timeIntervalSince1970 }).max(by: { $0.at < $1.at }) else { return .stale }
        return .at(percent: newest.weeklyPercent!, resets: Date(timeIntervalSince1970: newest.resetsAt!))
    }
}
