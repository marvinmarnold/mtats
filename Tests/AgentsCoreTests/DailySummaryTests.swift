// SPDX-License-Identifier: MIT
import XCTest
@testable import AgentsWidget
@testable import AgentsCore

/// All names and numbers here are made up.
final class DailySummaryTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var sent: [String] = []
    private var daily = DailySummary()
    private var delivery = DailySummary.Delivery.accepted
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("daily-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: folder.lastPathComponent)!
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2031, month: 3, day: day, hour: hour, minute: minute))!
    }
    private func line(_ project: String, _ model: String = "claude-sonnet-1", i: Int = 0, o: Int = 0, w: Int = 0, h: Int = 0, r: Int = 0) -> String {
        #"{"t":1,"s":"s","p":"\#(project)","m":"\#(model)","i":\#(i),"o":\#(o),"w":\#(w),"h":\#(h),"r":\#(r)}"#
    }
    private func write(_ day: Int, _ lines: [String]) throws {
        try Data(lines.joined(separator: "\n").utf8).write(to: folder.appendingPathComponent("usage-2031-03-\(String(format: "%02d", day)).jsonl"))
    }
    @discardableResult private func check(_ now: Date) -> [DailySummary.Project] {
        daily.check(now: now, calendar: calendar, folder: folder, defaults: defaults) {
            if delivery == .accepted { sent.append($0) }
            return delivery
        }
    }

    func testTheWeights() throws {
        try write(9, [line("in", i: 1000), line("out", o: 1000), line("write", w: 1000), line("hour", w: 1000, h: 1000), line("read", r: 1000),
                      line("opus", "claude-opus-1", i: 1000), line("unknown", "other", i: 1000)])
        let shares = Dictionary(uniqueKeysWithValues: check(date(10, 8)).map { ($0.name, $0.share) })
        let unit = shares["in"]!
        for (name, times) in [("out", 5.0), ("write", 1.25), ("hour", 2), ("read", 0.05), ("opus", 2), ("unknown", 1)] {
            XCTAssertEqual(shares[name]! / unit, times, accuracy: 1e-9, name)
        }
    }

    func testABrokenLineIsSkippedAndTurnsOfOneProjectAddUp() throws {
        try write(9, [line("website", i: 100, o: 1, w: 2, r: 3), "{\"p\":\"web", "", line("website", i: 100), line("api", i: 100)])
        XCTAssertEqual(check(date(10, 8)).map(\.name), ["website", "api"])
        XCTAssertEqual(check(date(10, 8))[0].tokens, 206)
    }

    func testOneSummaryADayAlsoAfterSleepPastNine() throws {
        try write(9, [line("website", i: 7), line("api", i: 2), line("docs", i: 1), line("tiny", i: 0)])
        check(date(10, 8, 59))
        XCTAssertEqual(sent, [])
        check(date(10, 14))
        check(date(10, 14, 5))
        daily = DailySummary() // the app was started again
        check(date(10, 15))
        XCTAssertEqual(sent, ["Yesterday: website 70%, api 20%, docs 10%"])
        try write(10, [line("api", i: 1)])
        check(date(11, 9))
        XCTAssertEqual(sent.last, "Yesterday: api 100%")
        XCTAssertEqual(sent.count, 2)
    }

    func testWhileTheQuestionIsOpenTheSummaryWaitsAndThenGoesOnce() throws {
        try write(9, [line("website", i: 1)])
        delivery = .open
        check(date(10, 9))
        XCTAssertNil(defaults.string(forKey: DailySummary.sentKey), "not sent, so not counted")
        daily = DailySummary() // also after a restart
        check(date(10, 9, 1))
        delivery = .accepted
        check(date(10, 11))
        check(date(10, 11, 1))
        XCTAssertEqual(sent, ["Yesterday: website 100%"])
    }

    func testDeniedIsNotTriedAgainThatDay() throws {
        try write(9, [line("website", i: 1)])
        delivery = .denied
        check(date(10, 9))
        delivery = .accepted
        check(date(10, 15))
        XCTAssertEqual(sent, [])
    }

    func testADayWithNoUseSendsNothing() {
        XCTAssertEqual(check(date(10, 12)), [])
        XCTAssertEqual(sent, [])
    }

    func testTheSwitchOff() throws {
        try write(9, [line("website", i: 1)])
        defaults.set(false, forKey: DailySummary.onKey)
        XCTAssertEqual(check(date(10, 12)).count, 1, "the panel still has the list")
        XCTAssertEqual(sent, [])
    }

    /// The score's boards read 30 days, so a month of files stays.
    func testFilesOlderThanThirtyOneDaysGo() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("usage-2031-02-01.jsonl"), withIntermediateDirectories: false)
        for name in ["usage-2031-02-06.jsonl", "usage-2031-02-07.jsonl", "usage-1.jsonl"] { try Data().write(to: folder.appendingPathComponent(name)) }
        check(date(10, 8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
                       ["usage-1.jsonl", "usage-2031-02-01.jsonl", "usage-2031-02-07.jsonl"], "only the app's own day files go")
    }

    func testAFlightWestwardsBringsNoDayRoundAgain() throws {
        try write(8, [line("website", i: 1)]); try write(9, [line("api", i: 1)])
        check(date(10, 12))
        check(date(9, 12))
        XCTAssertEqual(sent, ["Yesterday: api 100%"])
    }

    func testALineThatCameAfterMidnightIsInTheSummary() throws {
        try write(9, [line("website", i: 1)])
        check(date(10, 0, 1))
        try write(9, [line("website", i: 1), line("api", i: 1)])
        check(date(10, 9))
        XCTAssertEqual(sent, ["Yesterday: api 50%, website 50%"])
    }

    func testTheHomeFolderIsNotCalledByItsName() {
        XCTAssertEqual(DailySummary.plain("ada", home: "/Users/ada"), "home folder")
        XCTAssertEqual(DailySummary.plain("", home: "/Users/ada"), "no folder")
        XCTAssertEqual(DailySummary.plain("website", home: "/Users/ada"), "website")
        XCTAssertEqual(DailySummary.percent(0.004), "<1%")
    }

    func testThePanelRows() {
        let rows = AgentsWidget.reading(AgentSummary(agents: []), weekly: .notSetUp,
                                        yesterday: [.init(name: "website", tokens: 1_200_000, share: 0.6)]).rows.map { "\($0.label)|\($0.value)" }
        XCTAssertTrue(rows.joined(separator: "\n").contains("|Yesterday by project\nwebsite|60% · 1.2M tokens\n|A cached token weighs less. Claude Code only."), "\(rows)")
    }
}
