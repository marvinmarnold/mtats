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

    /// Whether the week runs out before it resets if use goes on as it has so far. The first day counts as a whole
    /// one, so that one busy hour is not taken for the pace of a week.
    public func runsOut(now: Date) -> Bool {
        guard case .at(let percent, let resets) = self else { return false }
        let week = 7 * 86400.0, gone = min(max(week - resets.timeIntervalSince(now), 86400), week)
        return percent * week / gone >= 100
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
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        // The newest first, and only ordinary files of a sensible size: opening a pipe would never return.
        let files = entries.compactMap { url -> (url: URL, changed: Date, size: Int)? in
            guard url.pathExtension == "json", let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true,
                  let changed = v.contentModificationDate, let size = v.fileSize, size <= fileCap else { return nil }
            return (url, changed, size)
        }.sorted { $0.changed > $1.changed }.prefix(filesCap)
        var next: [String: Cache.Seen] = [:]
        cache.opened = 0
        for file in files {
            let name = file.url.lastPathComponent
            if let old = cache.files[name], old.changed == file.changed, old.size == file.size { next[name] = old; continue }
            cache.opened += 1
            var seen = Cache.Seen(changed: file.changed, size: file.size, reading: nil)
            if let handle = try? FileHandle(forReadingFrom: file.url), let data = try? handle.read(upToCount: fileCap),
               let f = try? JSONDecoder().decode(File.self, from: data), (f.tool ?? "claude") == "claude",
               let percent = f.reading.weeklyPercent, let resets = f.reading.resetsAt {
                let heard = f.reading.limitAt ?? 0
                if [heard, percent, resets].allSatisfy(\.isFinite) { seen.reading = (heard, min(max(percent, 0), 100), resets) }
            }
            next[name] = seen
        }
        cache.files = next
        let readings = next.values.compactMap(\.reading)
        guard !readings.isEmpty else { return .notSetUp }
        // The one heard last. Those with no proof of when lose to any with proof; among them the newest window
        // counts and then the lower figure, as an idle session keeps an old and higher one.
        guard let newest = readings.filter({ $0.resets > now.timeIntervalSince1970 })
            .max(by: { ($0.heard, $0.resets, -$0.percent) < ($1.heard, $1.resets, -$1.percent) }) else { return .stale }
        return .at(percent: newest.percent, resets: Date(timeIntervalSince1970: newest.resets))
    }
}
