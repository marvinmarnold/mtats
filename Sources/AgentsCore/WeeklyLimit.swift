// SPDX-License-Identifier: MIT
// Claude's weekly percent, from the small files the status line helper keeps, one for each session. The panel and
// the terminal bar both read it here.
import Foundation

public enum WeeklyLimit: Equatable, Sendable {
    /// No file has ever held a percent.
    case notSetUp
    /// The last one seen is of a week that has ended.
    case stale
    case at(percent: Double, resets: Date)

    /// Whether the week runs out before it resets at the pace so far. The first day counts as a whole one.
    public func runsOut(now: Date) -> Bool { exhaustsAt(now: now) != nil }

    /// When the week runs out at the current pace, nil if it resets first. The first day counts as a whole one.
    public func exhaustsAt(now: Date) -> Date? {
        guard case .at(let percent, let resets) = self, percent > 0 else { return nil }
        let week = 7 * 86400.0, left = resets.timeIntervalSince(now)
        let elapsed = min(max(week - left, 86400), week)
        let exhausts = now.addingTimeInterval(elapsed * (100 - percent) / percent)
        return exhausts <= resets ? exhausts : nil
    }

    public static var folder: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/mtats/agents") }

    static let fileCap = 65536, filesCap = 200

    /// What each file held when it was last read, so that an unchanged one is not read again.
    public struct Cache {
        struct Seen { var changed: Date, size: Int, reading: (heard: Double, percent: Double, resets: Double)? }
        var files: [String: Seen] = [:]
        /// How many files the last call opened.
        var opened = 0
        public init() {}
    }

    public static func read(folder: URL = folder, cache: inout Cache, now: Date) -> WeeklyLimit {
        struct File: Decodable {
            struct Reading: Decodable { var limitAt, weeklyPercent, resetsAt: Double? }
            var tool: String?
            var reading: Reading
        }
        var entries: [(name: String, changed: Date, size: Int)] = []
        scan(folder.path) { at, name in
            // Only ordinary files of a sensible size: opening a pipe would never return.
            guard name.hasSuffix(".json"), let s = status(at, name), s.mode & S_IFMT == S_IFREG, s.size <= fileCap else { return }
            entries.append((name, s.modified, s.size))
        }
        // The newest first.
        let files = entries.sorted { $0.changed > $1.changed }.prefix(filesCap)
        var next: [String: Cache.Seen] = [:]
        cache.opened = 0
        for file in files {
            let name = file.name
            if let old = cache.files[name], old.changed == file.changed, old.size == file.size { next[name] = old; continue }
            cache.opened += 1
            var seen = Cache.Seen(changed: file.changed, size: file.size, reading: nil)
            if let handle = try? FileHandle(forReadingFrom: folder.appendingPathComponent(name)), let data = try? handle.read(upToCount: fileCap),
               let f = try? JSONDecoder().decode(File.self, from: data), (f.tool ?? "claude") == "claude",
               let percent = f.reading.weeklyPercent, let resets = f.reading.resetsAt {
                let heard = f.reading.limitAt ?? 0
                if [heard, percent, resets].allSatisfy(\.isFinite) { seen.reading = (heard, min(max(percent, 0), 100), resets) }
            }
            next[name] = seen
        }
        cache.files = next
        let readings = next.values.compactMap(\.reading)
        // The helper's own figure for the week, which does not go down (see SessionStore.hear), comes first.
        if let data = try? Data(contentsOf: folder.appendingPathComponent("week.state")),
           let week = try? JSONDecoder().decode(File.self, from: data).reading, let percent = week.weeklyPercent,
           let resets = week.resetsAt, resets > now.timeIntervalSince1970 {
            return .at(percent: min(max(percent, 0), 100), resets: Date(timeIntervalSince1970: resets))
        }
        guard !readings.isEmpty else { return .notSetUp }
        // Without one, the one heard last. Those with no proof of when lose to any with proof; among them the newest window
        // counts and then the lower figure, as an idle session keeps an old and higher one.
        guard let newest = readings.filter({ $0.resets > now.timeIntervalSince1970 })
            .max(by: { ($0.heard, $0.resets, -$0.percent) < ($1.heard, $1.resets, -$1.percent) }) else { return .stale }
        return .at(percent: newest.percent, resets: Date(timeIntervalSince1970: newest.resets))
    }
}
