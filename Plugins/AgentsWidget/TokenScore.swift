// SPDX-License-Identifier: MIT
// Today's token score, from the lines the Claude Code mod appends, one for each turn: a point for each token Claude
// writes, worth less when most of the spend goes on re-reading. The mod shows the same number, so the formula is
// fixed. No transcript is read.
import AgentsCore
import Foundation
import MTatsPluginKit

public enum TokenScore {
    /// The most one call reads; a longer file is finished by the next calls.
    static let readCap = 1 << 22

    /// How far the day's file has been read, so that only new bytes are read again.
    public struct Cache {
        var file = "", offset = 0, size = 0, changed = Date.distantPast, tally = ScoreTally()
        /// The days before, and the day's file they were last listed for.
        var older: [String: (size: Int, changed: Date, tally: ScoreTally)] = [:], listed = "", olderOpened = 0
        /// The last read stopped at the cap, so the file may hold more.
        var more = false
        /// How many times the file has been opened.
        var opened = 0
        public init() {}
    }

    /// Nil when nothing has ever written such a file; 0 on a day with no turn yet.
    public static func read(folder: URL = WeeklyLimit.folder, cache: inout Cache, now: Date, calendar: Calendar = days) -> Int? {
        let file = "usage-\(day(now, calendar)).jsonl"
        if cache.file != file { (cache.file, cache.offset, cache.size, cache.changed, cache.tally) = (file, 0, 0, .distantPast, ScoreTally()) }
        let url = folder.appendingPathComponent(file)
        // Only an ordinary file: opening a pipe would never return.
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
              v.isRegularFile == true, let size = v.fileSize, let changed = v.contentModificationDate else {
            (cache.offset, cache.size, cache.changed, cache.tally) = (0, 0, .distantPast, ScoreTally())
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.contains { $0.hasPrefix("usage-") && $0.hasSuffix(".jsonl") } ? 0 : nil
        }
        if size < cache.offset { (cache.offset, cache.tally) = (0, ScoreTally()) }
        // Unchanged and read to the end, or to a line still being written.
        if size != cache.size || changed != cache.changed || cache.more, let handle = try? FileHandle(forReadingFrom: url) {
            cache.opened += 1
            (cache.size, cache.changed, cache.more) = (size, changed, false)
            if (try? handle.seek(toOffset: UInt64(cache.offset))) != nil, let data = try? handle.read(upToCount: readCap) {
                cache.more = data.count == readCap
                if let end = data.lastIndex(of: UInt8(ascii: "\n")) {
                    let whole = data[data.startIndex...end]
                    for line in whole.split(separator: UInt8(ascii: "\n")) { cache.tally.add(Data(line)) }
                    cache.offset += whole.count
                } else if data.count == readCap {
                    cache.offset += data.count // no line is this long
                }
            }
        }
        return cache.tally.all.score
    }

    /// Reads each of the 29 days before today that is new or has changed; a file over the cap is left out.
    static func readOlder(folder: URL, cache: inout Cache, now: Date, calendar: Calendar) {
        let today = day(now, calendar), from = day(calendar.date(byAdding: .day, value: -29, to: now) ?? now, calendar)
        var older: [String: (size: Int, changed: Date, tally: ScoreTally)] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            guard let found = name.wholeMatch(of: #/usage-([0-9]{4}-[0-9]{2}-[0-9]{2})\.jsonl/#) else { continue }
            let date = String(found.1), url = folder.appendingPathComponent(name)
            guard date >= from, date < today,
                  let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  v.isRegularFile == true, let size = v.fileSize, size <= readCap, let changed = v.contentModificationDate else { continue }
            if let had = cache.older[date], had.size == size, had.changed == changed {
                older[date] = had
            } else if let data = try? Data(contentsOf: url) {
                cache.olderOpened += 1
                var tally = ScoreTally()
                // A line still being written does not count.
                for line in data.prefix(through: data.lastIndex(of: UInt8(ascii: "\n")) ?? -1).split(separator: UInt8(ascii: "\n")) {
                    tally.add(Data(line))
                }
                older[date] = (size, changed, tally)
            }
        }
        (cache.older, cache.listed) = (older, cache.file)
    }

    /// One count for the widget. The older files are looked at only for an open panel: as it opens, and on a new day.
    static func count(folder: URL = WeeklyLimit.folder, cache: inout Cache, context: SampleContext, names: [String: String]?,
                      now: Date, calendar: Calendar = days) -> (score: Int?, board: ScoreBoard?) {
        guard let score = read(folder: folder, cache: &cache, now: now, calendar: calendar) else { return (nil, nil) }
        if context.panelOpen, context.reason == .panelOpened || cache.listed != cache.file {
            readOlder(folder: folder, cache: &cache, now: now, calendar: calendar)
        }
        let listed = cache.listed == cache.file
        return (score, ScoreBoard(today: cache.tally, older: listed ? cache.older.mapValues(\.tally) : [:], read: listed,
                                  names: names, now: now, calendar: calendar))
    }

    /// The mod names its files by the Gregorian calendar, whatever the Mac is set to.
    public static var days: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
    static func day(_ date: Date, _ calendar: Calendar) -> String {
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    /// What one turn is worth; a missing or bad value counts as 0.
    static func points(_ line: Data) -> Double {
        var tally = ScoreTally()
        tally.add(line)
        return tally.all.points
    }

    /// For the menu bar: 950, 48.2k, 1.206M. Cut, not rounded, so that it never shows more than was earned.
    public static func short(_ score: Int) -> String {
        if score < 1000 { return "\(score)" }
        if score < 1_000_000 { return String(format: "%d.%dk", score / 1000, score % 1000 / 100) }
        return String(format: "%d.%03dM", score / 1_000_000, score % 1_000_000 / 1000)
    }

    /// For the panel: 1,206,469.
    public static func full(_ score: Int) -> String { score.formatted(.number.locale(Locale(identifier: "en_US"))) }
}
