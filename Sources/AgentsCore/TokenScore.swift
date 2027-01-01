// SPDX-License-Identifier: MIT
// Today's token score, from the lines the Claude Code mod appends, one for each turn: a point for each token Claude
// writes, worth less when most of the spend goes on re-reading. The mod shows the same number, so the formula is
// fixed. No transcript is read.
import Foundation

public enum TokenScore {
    /// The most one call reads; a longer file is finished by the next calls.
    static let readCap = 1 << 22

    /// How far the day's file has been read, so that only new bytes are read again.
    public struct Cache {
        var file = "", offset = 0, size = 0, changed = Date.distantPast, points = 0.0
        /// The last read stopped at the cap, so the file may hold more.
        var more = false
        /// How many times the file has been opened.
        var opened = 0
        public init() {}
    }

    /// Nil when nothing has ever written such a file; 0 on a day with no turn yet.
    public static func read(folder: URL = WeeklyLimit.folder, cache: inout Cache, now: Date, calendar: Calendar = days) -> Int? {
        let file = "usage-\(day(now, calendar)).jsonl"
        if cache.file != file { (cache.file, cache.offset, cache.size, cache.changed, cache.points) = (file, 0, 0, .distantPast, 0) }
        let url = folder.appendingPathComponent(file)
        // Only an ordinary file: opening a pipe would never return.
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
              v.isRegularFile == true, let size = v.fileSize, let changed = v.contentModificationDate else {
            (cache.offset, cache.size, cache.changed, cache.points) = (0, 0, .distantPast, 0)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.contains { $0.hasPrefix("usage-") && $0.hasSuffix(".jsonl") } ? 0 : nil
        }
        if size < cache.offset { (cache.offset, cache.points) = (0, 0) }
        // Unchanged and read to the end, or to a line still being written.
        if size != cache.size || changed != cache.changed || cache.more, let handle = try? FileHandle(forReadingFrom: url) {
            cache.opened += 1
            (cache.size, cache.changed, cache.more) = (size, changed, false)
            if (try? handle.seek(toOffset: UInt64(cache.offset))) != nil, let data = try? handle.read(upToCount: readCap) {
                cache.more = data.count == readCap
                if let end = data.lastIndex(of: UInt8(ascii: "\n")) {
                    let whole = data[data.startIndex...end]
                    cache.points += whole.split(separator: UInt8(ascii: "\n")).reduce(0) { $0 + points(Data($1)) }
                    cache.offset += whole.count
                } else if data.count == readCap {
                    cache.offset += data.count // no line is this long
                }
            }
        }
        return Int(min(cache.points.rounded(), 1e15))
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
        guard let turn = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return 0 }
        func count(_ key: String) -> Double {
            // JSON's true is an NSNumber too, and it is a bad value.
            guard let number = turn[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return 0 }
            let n = number.doubleValue
            return n >= 0 && n <= 1e12 ? n : 0
        }
        let o = count("o"), w = count("w"), h = min(count("h"), w)
        let spend = count("i") + 1.25 * (w - h) + 2 * h + 0.1 * count("r") + 5 * o
        return spend > 0 ? o * (5 * o / spend) : 0
    }

    /// For the menu bar: 950, 48.2k, 1.206M. Cut, not rounded, so that it never shows more than was earned.
    static func short(_ score: Int) -> String {
        if score < 1000 { return "\(score)" }
        if score < 1_000_000 { return String(format: "%d.%dk", score / 1000, score % 1000 / 100) }
        return String(format: "%d.%03dM", score / 1_000_000, score % 1_000_000 / 1000)
    }

    /// For the panel: 1,206,469.
    static func full(_ score: Int) -> String { score.formatted(.number.locale(Locale(identifier: "en_US"))) }
}
