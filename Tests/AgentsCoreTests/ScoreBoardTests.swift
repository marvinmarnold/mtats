// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import AgentsWidget
@testable import AgentsCore

/// `Tests/Fixtures/score.json` is made up and shared with the mod: both must give what it expects.
final class ScoreBoardTests: XCTestCase {
    private var folder: URL!
    private var cache = TokenScore.Cache()
    private var fixture: [String: Any] = [:]
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private var expect: [String: Any] { fixture["expect"] as! [String: Any] }
    private var names: [String: String] { fixture["names"] as! [String: String] }
    private var files: [String: [String]] { fixture["days"] as! [String: [String]] }

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/score.json")
        fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("board-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ date: String, _ lines: [String]) throws {
        // The last line of the fixture's today has no newline, so it does not count yet.
        let text = lines.joined(separator: "\n") + (date == "2031-03-10" ? "" : "\n")
        try Data(text.utf8).write(to: folder.appendingPathComponent("usage-\(date).jsonl"))
    }
    /// The fixture's files up to a day, which is then today.
    private func files(upTo date: String) throws {
        for (day, lines) in files where day <= date { try write(day, lines) }
    }
    private func count(_ date: String = "2031-03-10", open: Bool = true, reason: SampleContext.Reason = .panelOpened,
                       listed: [String: String]?? = nil) -> ScoreBoard? {
        let n = date.split(separator: "-").map { Int($0)! }
        let now = calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: 12))!
        let context = SampleContext(reason: reason, now: now, lowPower: false, lookupAllowed: false, panelOpen: open)
        return TokenScore.count(folder: folder, cache: &cache, context: context, names: listed ?? names, now: now, calendar: calendar).board
    }
    private func rows(_ entries: [ScoreBoard.Entry], _ id: (ScoreBoard.Entry) -> String = { $0.id }) -> [String] {
        entries.prefix(5).map { "\(id($0)) \($0.sum.score) \($0.sum.percent)" }
    }
    private func wanted(_ key: String) -> [String] { (expect[key] as! [[Any]]).map { "\($0[0]) \($0[1]) \($0[2])" } }
    private func causes(_ list: [ScoreBoard.Cause]) -> [String] {
        let ids = ["Re-reading": "reread", "Storing new context": "store", "First turns of new sessions": "start", "Coming back after an hour": "pause"]
        return list.map { "\(ids[$0.label]!) \(Int($0.percent.rounded())) \($0.session ?? "-")" }
    }

    func testTheFixture() throws {
        try files(upTo: "2031-03-10")
        let board = try XCTUnwrap(count())
        XCTAssertEqual(board.today.all.score, expect["score"] as? Int)
        XCTAssertEqual(Int(board.today.all.written), expect["written"] as? Int)
        XCTAssertEqual(board.split, expect["split"] as? [Int])
        let last = try XCTUnwrap(board.today.last), want = expect["last"] as! [String: Any]
        XCTAssertEqual(last.sum.score, want["points"] as? Int)
        XCTAssertEqual(Int(last.sum.written), want["written"] as? Int)
        XCTAssertEqual(last.sum.split(reread: last.reread), want["split"] as? [Int])
        XCTAssertEqual(causes(board.causes), wanted("causes"))
        let sessions = ScoreBoard.mostPoints(board.sessions)
        XCTAssertEqual(rows(sessions), wanted("sessions"))
        XCTAssertEqual(rows(ScoreBoard.mostPoints(board.projects)), wanted("projects"))
        XCTAssertEqual(rows(ScoreBoard.mostPoints(board.days)), wanted("days"))
        XCTAssertEqual(rows(ScoreBoard.bestShare(board.sessions)), wanted("shareSessions"))
        XCTAssertEqual(rows(ScoreBoard.bestShare(board.projects)), wanted("shareProjects"))
        XCTAssertEqual(rows(ScoreBoard.bestShare(board.days)), wanted("shareDays"))
        XCTAssertEqual(board.dayCount, expect["dayCount"] as? Int)
        for (date, label) in expect["dayLabels"] as! [String: String] { XCTAssertEqual(board.dayLabel(date), label) }
        let timed = expect["timed"] as! [String: Double], labels = expect["labels"] as! [String: String]
        for entry in sessions.prefix(5) {
            var label = labels[entry.id]!
            if let t = timed[entry.id] {
                label = label.replacingOccurrences(of: ", ended", with: String(format: " %02d:%02d", Int(t) / 3600 % 24, Int(t) / 60 % 60))
            }
            XCTAssertEqual(entry.name, label)
        }
    }

    func testNamesAsTheModGivesThem() throws {
        let turn = { (t: Int, s: String, p: String, o: Int) in #"{"t":\#(t),"s":"\#(s)","p":"\#(p)","o":\#(o)}"# }
        // A live session named by its folder and an ended one of that folder, far apart on the board.
        try write("2031-03-10", [turn(60, "a", "kite", 900), turn(120, "b", "kite", 100), turn(180, "c", "Zed", 500),
                                 turn(240, "d", "apple", 500), turn(300, "e", "fern", 50), ""])
        func names(_ listed: [String: String]?) throws -> [String] {
            ScoreBoard.mostPoints(try XCTUnwrap(count(listed: .some(listed))).sessions).map(\.name)
        }
        XCTAssertEqual(try names(["a": "kite", "e": ""]), ["kite", "apple, ended", "Zed, ended", "kite, ended", "fern, ended"])
        XCTAssertEqual(try names(["a": "kite, ended"]).filter { $0.hasPrefix("kite") }, ["kite 00:01", "kite 00:02"])
        XCTAssertEqual(try names([:]), ["kite 00:01", "apple, ended", "Zed, ended", "kite 00:02", "fern, ended"])
        XCTAssertEqual(try names(nil), ["kite 00:01", "apple", "Zed", "kite 00:02", "fern"])
        XCTAssertEqual(try names(["a": "ti\u{7}d\u{202E}e"]).first, "tide")
    }

    func testPercentsAllCountedAndOtherFileNames() throws {
        XCTAssertEqual(ScoreTally.Sum(points: 29, written: 200).percent, 15)
        try write("2031-03-10", [#"{"t":1,"s":"s1","p":"kite","o":100}"#, ""])
        try write("2031-03-0x", [#"{"t":1,"s":"s1","p":"kite","o":100}"#])
        let board = try XCTUnwrap(count())
        XCTAssertTrue(board.older.isEmpty)
        XCTAssertTrue(board.rows.contains(Row("", "Each token Claude writes is a point. Today as good as all of them counted.")))
    }

    func testTheTipsOfEachDay() throws {
        for (date, tips) in expect["tips"] as! [String: [[Any]]] {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            cache = TokenScore.Cache()
            try files(upTo: date)
            XCTAssertEqual(causes(try XCTUnwrap(count(date)).tips), tips.map { "\($0[0]) \($0[1]) \($0[2])" }, date)
        }
    }

    func testThePanelRows() throws {
        try files(upTo: "2031-03-10")
        let rows = try XCTUnwrap(count()).rows
        XCTAssertEqual(rows, [
            Row("Token score", "43,250 · 45% counted"),
            Row("Last turn +3,600", "30% of 12.0k counted"),
            Row("", "Each token Claude writes is a point, but only part counts: today re-reading took 33%, storing context 22%."),
            Row("", "Re-reading took 33%, most in tide. Start a new session when the task changes, or /compact a long one."),
            Row("", "Most points"),
            Row("Session today", "moth · 21,600"),
            Row("Project, 7 days", "kite · 32,800"),
            Row("Day, 30 days", "Sun 9 Feb · 50,000"),
            Row("", "Best share counted"),
            Row("Session today", "moth · 51%"),
            Row("Project, 7 days", "ash · 46%"),
            Row("Day, 30 days", "Sun 9 Feb · 50%"),
            Row("", "Best share needs 20k tokens written. /mtats score in Claude Code has the full boards and a card to share."),
        ])
        // The app draws 64 rows at most, and keeps both boards whole when each is a heading and labelled rows, then one note.
        let many = (0..<40).map { AgentEntry(id: "\($0)", name: "n", state: .working) }
        let stopped = AgentEntry(id: "x", name: "n", state: .idle, live: false)
        let reading = AgentsWidget.reading(AgentSummary(agents: many + [stopped], busiest: "n"), weekly: .at(percent: 9, resets: Date()),
                                           board: count())
        XCTAssertLessThanOrEqual(reading.rows.count, 59)
        XCTAssertEqual(Array(reading.rows.suffix(rows.count)), rows)
        for heading in ["Most points", "Best share counted"] {
            XCTAssertFalse(heading.contains { $0.isNumber || $0 == "." })
        }
    }

    func testNoFileNothingTodayAndTheFirstDay() throws {
        XCTAssertNil(count())
        try write("2031-03-09", files["2031-03-09"]!)
        let quiet = try XCTUnwrap(count()).rows
        XCTAssertEqual(quiet.prefix(2), [Row("Token score", "0"), Row("", "Nothing finished yet today.")])
        XCTAssertEqual(quiet.map(\.label).filter { !$0.isEmpty }, ["Token score", "Project, 7 days", "Day, 2 days", "Project, 7 days", "Day, 2 days"])
        XCTAssertTrue(quiet.last!.value.hasPrefix("Best share needs"))

        try FileManager.default.removeItem(at: folder.appendingPathComponent("usage-2031-03-09.jsonl"))
        try write("2031-03-10", [#"{"t":1,"s":"s1","p":"kite","o":100}"#, ""])
        let first = try XCTUnwrap(count()).rows
        XCTAssertFalse(first.contains { $0.label.hasPrefix("Day") })
        XCTAssertFalse(first.contains { $0.value.contains("took 0%, most") })
        // Under 20k written: no tip, and no place by share, so no heading for it.
        XCTAssertFalse(first.contains { $0.value.hasPrefix("Re-reading") || $0.value == "Best share counted" })
    }

    func testOlderFilesAreReadOnlyForAnOpenPanel() throws {
        try files(upTo: "2031-03-10")
        let closed = try XCTUnwrap(count(open: false, reason: .tick))
        XCTAssertEqual(cache.olderOpened, 0)
        XCTAssertEqual(closed.rows.map(\.label).filter { $0.contains("day") || $0.contains("Day") }, ["Session today", "Session today"])
        XCTAssertTrue(closed.tips.isEmpty)
        _ = count()
        let opened = cache.olderOpened
        XCTAssertEqual(opened, 5, "day 31 back is left out")
        _ = count(reason: .tick)
        _ = count()
        XCTAssertEqual(cache.olderOpened, opened, "an unchanged file is not opened again")
        XCTAssertEqual(count(open: false, reason: .tick)?.read, true)
        // A new day while the panel is closed: not read until it is open.
        XCTAssertFalse(try XCTUnwrap(count("2031-03-11", open: false, reason: .tick)).read)
        XCTAssertTrue(try XCTUnwrap(count("2031-03-11", reason: .tick)).read)
    }

    func testTheFilesAreNamedByTheGregorianCalendar() {
        XCTAssertEqual(TokenScore.days.identifier, .gregorian)
        XCTAssertEqual(TokenScore.days.timeZone, .current)
        // Noon in UTC on 10 March 2031.
        XCTAssertTrue(TokenScore.day(Date(timeIntervalSince1970: 1_930_910_400), TokenScore.days).hasPrefix("2031-03-"))
    }
}
