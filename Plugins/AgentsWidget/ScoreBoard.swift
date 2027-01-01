// SPDX-License-Identifier: MIT
// Why the token score is what it is, and the boards of one's own sessions, projects and days, from the day files alone.
import AgentsCore
import Foundation
import MTatsPluginKit

/// The totals of one day file, one line at a time.
struct ScoreTally {
    struct Sum {
        var points = 0.0, written = 0.0
        var score: Int { Int(min(points.rounded(), 1e15)) }
        var percent: Int { share(points) }
        func share(_ part: Double) -> Int { written > 0 ? Int((100 * part / written).rounded()) : 0 }
        /// Counted, lost to re-reading, lost to storing: 100 together.
        func split(reread: Double) -> [Int] {
            let again = min(share(reread), 100 - percent)
            return [percent, again, 100 - percent - again]
        }
        static func += (a: inout Sum, b: Sum) { (a.points, a.written) = (a.points + b.points, a.written + b.written) }
    }
    /// `opening` is what its first line here lost to storing: why is known only from the days before.
    struct Session {
        var project: String, first: Double, last: Double, opening = 0.0, openingStores = false
        var sum = Sum(), reread = 0.0, store = 0.0, paused = 0.0
    }
    var all = Sum(), reread = 0.0, store = 0.0, last: (sum: Sum, reread: Double)?
    var sessions: [String: Session] = [:], projects: [String: Sum] = [:]

    mutating func add(_ line: Data) {
        guard let turn = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
        func count(_ key: String) -> Double {
            // JSON's true is an NSNumber too, and it is a bad value.
            guard let number = turn[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return 0 }
            let n = number.doubleValue
            return n >= 0 && n <= 1e12 ? n : 0
        }
        let o = count("o"), w = count("w"), h = min(count("h"), w), t = count("t")
        let out = 5 * o, again = 0.1 * count("r"), kept = count("i") + 1.25 * (w - h) + 2 * h, spend = kept + again + out
        func part(_ x: Double) -> Double { spend > 0 ? o * (x / spend) : 0 }
        let sum = Sum(points: part(out), written: o), lost = (reread: part(again), store: part(kept))
        all += sum
        (reread, store) = (reread + lost.reread, store + lost.store)
        if o > 0 { last = (sum, lost.reread) }
        guard let id = turn["s"] as? String, !id.isEmpty, let p = turn["p"] as? String, !p.isEmpty else { return }
        projects[p, default: Sum()] += sum
        var session = sessions[id] ?? Session(project: p, first: t, last: t, opening: lost.store, openingStores: kept > again)
        if sessions[id] != nil, t - session.last >= 3600, kept > again { session.paused += lost.store }
        session.last = t
        session.sum += sum
        (session.reread, session.store) = (session.reread + lost.reread, session.store + lost.store)
        sessions[id] = session
    }
}

/// What the panel says about the score. The mod's pane works out the same numbers from the same files.
struct ScoreBoard {
    struct Entry {
        var id, name: String
        var sum: ScoreTally.Sum
        /// What orders two with the same figures: the name before a session's time was added to it.
        var tie: String
    }
    struct Cause {
        var label, words: String
        var percent: Double
        /// The session that lost most to it.
        var session: String?
    }

    /// The fewest tokens written for a place by share, and for a tip.
    static let bar = 20_000.0

    let today: ScoreTally
    /// The days before today, by date.
    let older: [String: ScoreTally]
    /// Whether the older files have been read since the day began.
    let read: Bool
    /// The session list's names by id; nil where there is no list.
    let names: [String: String]?
    let now: Date, calendar: Calendar

    private func day(_ back: Int) -> String { TokenScore.day(calendar.date(byAdding: .day, value: -back, to: now) ?? now, calendar) }

    var split: [Int] { today.all.split(reread: today.reread) }

    /// Where the tokens written went besides the score, the most first.
    var causes: [Cause] {
        let dates = older.keys.sorted(by: >)
        let lost: [(id: String, by: [Double])] = today.sessions.sorted { $0.key < $1.key }.map { id, s in
            let before = dates.lazy.compactMap { older[$0]?.sessions[id]?.last }.first
            let start = before == nil && !older.isEmpty ? s.opening : 0
            let paused = s.paused + (before.map { s.openingStores && s.first - $0 >= 3600 } == true ? s.opening : 0)
            return (id, [s.reread, s.store - start - paused, start, paused])
        }
        let started = lost.reduce(0) { $0 + $1.by[2] }, paused = lost.reduce(0) { $0 + $1.by[3] }
        let totals = [today.reread, today.store - started - paused, started, paused]
        let words = [
            ("Re-reading", "Start a new session when the task changes, or /compact a long one."),
            ("Storing new context", "Ask for the part you need, not whole files and logs."),
            ("First turns of new sessions", "Keep the first ask small, and trim what loads: CLAUDE.md, plugins, MCP servers."),
            ("Coming back after an hour", "It is all stored again. /compact before a long break, or start a new session."),
        ]
        return words.indices.map { i in
            let most = lost.max { $0.by[i] < $1.by[i] }
            return Cause(label: words[i].0, words: words[i].1, percent: today.all.written > 0 ? totals[i] / today.all.written * 100 : 0,
                         session: (most?.by[i] ?? 0) > 0 ? most?.id : nil)
        }.enumerated().sorted { ($1.element.percent, $0.offset) < ($0.element.percent, $1.offset) }.map(\.element)
    }

    var tips: [Cause] { read && today.all.written >= Self.bar ? Array(causes.filter { $0.percent >= 5 }.prefix(2)) : [] }

    var sessions: [Entry] {
        let listed = today.sessions.map { id, s in
            let name = names?[id].map(Self.plain) ?? ""
            return (id: id, s: s, name: name.isEmpty ? Self.plain(s.project) + (names == nil ? "" : ", ended") : name)
        }
        let uses = Dictionary(listed.map { ($0.name, 1) }, uniquingKeysWith: +)
        // Two of one name are told apart, in every place, by when each began.
        return listed.map { id, s, name in
            let bare = name.hasSuffix(", ended") ? String(name.dropLast(7)) : name
            let shown = uses[name] == 1 ? name : bare + " " + format("HH:mm", Date(timeIntervalSince1970: s.first))
            return Entry(id: id, name: shown, sum: s.sum, tie: name)
        }
    }
    /// Over 7 days, today included.
    var projects: [Entry] {
        var sums = today.projects
        for (date, tally) in older where date >= day(6) { sums.merge(tally.projects) { a, b in var a = a; a += b; return a } }
        return sums.map { Entry(id: $0.key, name: Self.plain($0.key), sum: $0.value, tie: Self.plain($0.key)) }
    }
    /// Over 30 days, today included.
    var days: [Entry] {
        (older.map { ($0.key, $0.value.all) } + [(day(0), today.all)]).map { Entry(id: $0.0, name: $0.0, sum: $0.1, tie: $0.0) }
    }
    /// How many days the days board covers: from the oldest file found.
    var dayCount: Int { (0..<30).last { older[day($0)] != nil }.map { $0 + 1 } ?? 1 }

    static func mostPoints(_ entries: [Entry]) -> [Entry] {
        entries.filter { $0.sum.written > 0 }.sorted { a, b in
            (a.sum.score, a.sum.percent) == (b.sum.score, b.sum.percent) ? tied(a, b) : (a.sum.score, a.sum.percent) > (b.sum.score, b.sum.percent)
        }
    }
    static func bestShare(_ entries: [Entry]) -> [Entry] {
        entries.filter { $0.sum.written >= bar }.sorted { a, b in
            (a.sum.percent, a.sum.score) == (b.sum.percent, b.sum.score) ? tied(a, b) : (a.sum.percent, a.sum.score) > (b.sum.percent, b.sum.score)
        }
    }
    /// By name as the mod orders them, which is not by code point.
    private static func tied(_ a: Entry, _ b: Entry) -> Bool {
        let order = a.tie.compare(b.tie, locale: Locale(identifier: "en_US"))
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
    }
    /// A name without control or direction characters, dropped as the mod drops them.
    private static func plain(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.filter {
            $0.properties.generalCategory != .control && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value)
        }))
    }

    func dayLabel(_ date: String) -> String {
        if date == day(0) { return "Today" }
        let n = date.split(separator: "-").compactMap { Int($0) }
        guard n.count == 3, let at = calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: 12)) else { return date }
        return format("EEE d MMM", at)
    }

    private func format(_ pattern: String, _ date: Date) -> String {
        let f = DateFormatter()
        (f.locale, f.calendar, f.timeZone, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), calendar, calendar.timeZone, pattern)
        return f.string(from: date)
    }

    /// The first row of each board, and why the score is what it is.
    var rows: [Row] {
        let written = today.all.written
        var rows = [Row("Token score", written > 0 ? "\(TokenScore.full(today.all.score)) · \(split[0])% counted" : "0")]
        if written == 0 { rows.append(Row("", "Nothing finished yet today.")) }
        if let last = today.last {
            rows.append(Row("Last turn +\(TokenScore.full(last.sum.score))",
                            "\(last.sum.percent)% of \(TokenScore.short(Int(min(last.sum.written, 1e15)))) counted"))
        }
        if written > 0 {
            let why = split[0] == 100 ? ". Today as good as all of them counted."
                : ", but only part counts: today re-reading took \(split[1])%, storing context \(split[2])%."
            rows.append(Row("", "Each token Claude writes is a point" + why))
        }
        let sessions = sessions
        if let tip = tips.first {
            let most = sessions.first { $0.id == tip.session }.map { ", most in " + $0.name } ?? ""
            rows.append(Row("", "\(tip.label) took \(Int(tip.percent.rounded()))%\(most). \(tip.words)"))
        }
        let boards: [(String, ([Entry]) -> [Entry], (Entry) -> String)] = [
            ("Most points", Self.mostPoints, { TokenScore.full($0.sum.score) }),
            ("Best share counted", Self.bestShare, { "\($0.sum.percent)%" }),
        ]
        for (title, order, figure) in boards {
            var group: [Row] = []
            let mine = order(sessions)
            if let first = mine.first { group.append(Row("Session today", "\(first.name) · \(figure(first))")) }
            if read, let first = order(projects).first { group.append(Row("Project, 7 days", "\(first.name) · \(figure(first))")) }
            if read, !older.isEmpty, let first = order(days).first {
                group.append(Row("Day, \(dayCount) days", "\(dayLabel(first.id)) · \(figure(first))"))
            }
            if !group.isEmpty { rows += [Row("", title)] + group }
        }
        rows.append(Row("", "Best share needs 20k tokens written. /mtats score in Claude Code has the full boards and a card to share."))
        return rows
    }
}
