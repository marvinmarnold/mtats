// SPDX-License-Identifier: MIT
// Which projects used the most tokens yesterday, from the lines the Claude Code mod appends, one for each turn
// (ADR-0012). No transcript is read and nothing leaves the Mac.
import AgentsCore
import Foundation

public struct DailySummary {
    public struct Project: Equatable, Sendable {
        public let name: String
        public let tokens: Int
        /// Of the day's weight, 0 to 1.
        public let share: Double
    }

    /// The switch, on when nothing is stored; the Settings page writes it.
    public static let onKey = "agentsDailySummary"
    static let sentKey = "agentsDailySummarySent"
    static let hour = 9
    /// The score's boards read 30 days of these files.
    static let keptDays = 31

    /// The weight of one input token by model family, against the others, and of a token read from the cache against
    /// an input token. A model that is none of these counts as the middle one.
    static let models: [(family: String, factor: Double, read: Double)] =
        [("haiku", 0.1, 0.1), ("sonnet", 2, 0.05), ("opus", 4, 0.05), ("fable", 8, 0.025)]
    /// What each kind of token weighs against an input token.
    static let output = 5.0, write = 1.25, writeHour = 2.0

    /// What macOS did with one: `open` while the person has not answered its question about notifications.
    public enum Delivery { case accepted, denied, open }

    private var day = "", tried = ""
    private var projects: [Project] = []

    public init() {}

    /// Yesterday's projects, the heaviest first. From 9:00 on, `notify` gets the summary in words, at each
    /// check until it was accepted or denied: once a day.
    public mutating func check(now: Date, calendar: Calendar = TokenScore.days, folder: URL = WeeklyLimit.folder,
                               defaults: UserDefaults = .standard, notify: (String) -> Delivery) -> [Project] {
        let today = TokenScore.day(now, calendar)
        let on = defaults.object(forKey: Self.onKey) as? Bool ?? true
        // A later day than the last one sent: a flight westwards must not bring a day round again.
        let due = on && calendar.component(.hour, from: now) >= Self.hour && today > defaults.string(forKey: Self.sentKey) ?? ""
        // Read again when the summary goes out, for a line that came in after midnight.
        if day != today || due && tried != today {
            let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
            let file = folder.appendingPathComponent("usage-\(TokenScore.day(yesterday, calendar)).jsonl")
            (day, projects) = (today, Self.projects(Self.isOrdinary(file) ? (try? Data(contentsOf: file)) ?? Data() : Data()))
            Self.clean(folder, before: TokenScore.day(calendar.date(byAdding: .day, value: -Self.keptDays, to: now) ?? now, calendar))
        }
        if due {
            tried = today
            if Self.text(projects).map(notify) != .open { defaults.set(today, forKey: Self.sentKey) }
        }
        return projects
    }

    static func projects(_ data: Data) -> [Project] {
        struct Turn: Decodable {
            var p, m: String
            var i, o, w, r: Int
            var h: Int?
        }
        var sums: [String: (tokens: Int, weight: Double)] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let t = try? JSONDecoder().decode(Turn.self, from: Data(line)),
                  [t.i, t.o, t.w, t.r, t.h ?? 0].allSatisfy({ (0...1_000_000_000_000).contains($0) }) else { continue }
            let hour = min(t.h ?? 0, t.w)
            let model = models.first { t.m.lowercased().contains($0.family) } ?? models[1]
            var weight = Double(t.i) + Double(t.o) * output + Double(t.r) * model.read
            weight += Double(t.w - hour) * write + Double(hour) * writeHour
            let old = sums[t.p] ?? (0, 0)
            sums[t.p] = (old.tokens + t.i + t.o + t.w + t.r, old.weight + weight * model.factor)
        }
        let total = sums.values.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return [] }
        return sums.map { Project(name: plain($0.key), tokens: $0.value.tokens, share: $0.value.weight / total) }
            .sorted { ($1.share, $0.name) < ($0.share, $1.name) }
    }

    /// The home folder is named after the person, so it is not called by its name.
    static func plain(_ folder: String, home: String = NSHomeDirectory()) -> String {
        folder.isEmpty ? "no folder" : folder == (home as NSString).lastPathComponent ? "home folder" : folder
    }

    static func text(_ projects: [Project]) -> String? {
        projects.isEmpty ? nil : "Yesterday: " + projects.prefix(3).map { "\($0.name) \(percent($0.share))" }.joined(separator: ", ")
    }

    public static func percent(_ share: Double) -> String { share < 0.005 ? "<1%" : String(format: "%.0f%%", share * 100) }

    public static func count(_ tokens: Int) -> String {
        tokens >= 1_000_000 ? String(format: "%.1fM", Double(tokens) / 1_000_000) : tokens >= 1000 ? "\(tokens / 1000)k" : "\(tokens)"
    }

    /// The days' files older than the ones kept; their names sort as their dates do.
    static func clean(_ folder: URL, before oldest: String) {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let name = file.lastPathComponent
            if name.wholeMatch(of: #/usage-[0-9]{4}-[0-9]{2}-[0-9]{2}\.jsonl/#) != nil, name < "usage-\(oldest)", isOrdinary(file) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Opening a pipe would never return, and a folder is never ours to delete.
    private static func isOrdinary(_ file: URL) -> Bool {
        (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }
}
