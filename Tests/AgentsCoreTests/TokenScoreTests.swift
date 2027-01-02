// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import AgentsCore
@testable import AgentsWidget

/// All numbers here are made up.
final class TokenScoreTests: XCTestCase {
    private var folder: URL!
    private var cache = TokenScore.Cache()
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("score-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func score(day: Int = 10, hour: Int = 12) -> Int? {
        let now = calendar.date(from: DateComponents(year: 2031, month: 3, day: day, hour: hour))!
        return TokenScore.read(folder: folder, cache: &cache, now: now, calendar: calendar)
    }
    private func write(_ text: String, day: Int = 10) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent("usage-2031-03-\(day).jsonl"))
    }
    private func points(_ json: String) -> Double { TokenScore.points(Data(json.utf8)) }

    func testTheFormula() {
        XCTAssertEqual(points(#"{"o":1000}"#), 1000)
        // spend = 100 + 1.25*600 + 2*400 + 0.1*5000 + 5*200 = 3150
        XCTAssertEqual(points(#"{"i":100,"o":200,"w":1000,"h":400,"r":5000}"#), 200 * 1000 / 3150.0, accuracy: 1e-9)
        // The hour part is never more than what was written to the cache.
        XCTAssertEqual(points(#"{"o":100,"w":10,"h":500}"#), 100 * 500 / 520.0, accuracy: 1e-9)
    }

    func testBadAndMissingValuesAreZero() {
        XCTAssertEqual(points(#"{"o":100,"i":"x","r":-5,"w":null}"#), 100)
        for bad in ["{}", #"{"o":true}"#, #"{"r":10}"#, #"{"o":-1}"#, "[1]", "not json", #"{"o":1e300}"#] { XCTAssertEqual(points(bad), 0, bad) }
    }

    func testAHalfWrittenLineWaitsAndOnlyNewBytesAreRead() throws {
        try write("{\"o\":10}\n{\"o\":2")
        XCTAssertEqual(score(), 10)
        XCTAssertEqual(score(), 10)
        XCTAssertEqual(cache.opened, 1, "an unchanged file is not opened again")
        try write("{\"o\":10}\n{\"o\":20}\ngarbage\n{\"o\":5}\n")
        XCTAssertEqual(score(), 35)
        try write("{\"o\":7}\n")
        XCTAssertEqual(score(), 7, "a shorter file is read again from the start")
    }

    func testAHugeFileIsReadInParts() throws {
        let line = "{\"o\":1}\n", count = TokenScore.readCap / line.utf8.count + 10
        try write(String(repeating: line, count: count))
        XCTAssertEqual(score(), count - 10)
        XCTAssertEqual(score(), count)
    }

    func testMidnightStartsAtZero() throws {
        try write("{\"o\":10}\n")
        XCTAssertEqual(score(hour: 23), 10)
        XCTAssertEqual(score(day: 11, hour: 0), 0)
        try write("{\"o\":3}\n", day: 11)
        XCTAssertEqual(score(day: 11, hour: 1), 3)
    }

    func testNoFileAtAllIsNotKnown() {
        XCTAssertNil(score())
    }

    func testTheNumbers() {
        let pairs = [(0, "0"), (950, "950"), (1000, "1.0k"), (48_299, "48.2k"), (999_999, "999.9k"),
                     (1_000_000, "1.000M"), (1_206_469, "1.206M")]
        for (n, text) in pairs { XCTAssertEqual(TokenScore.short(n), text) }
        XCTAssertEqual(TokenScore.full(1_206_469), "1,206,469")
    }

    func testTheOnTrackFigure() {
        let now = Date(timeIntervalSince1970: 1_000_000), week = 7 * 86400.0
        XCTAssertEqual(AgentsWidget.onTrack(now.addingTimeInterval(week * 3 / 4), now: now), 0.25)
        XCTAssertEqual(AgentsWidget.onTrack(now.addingTimeInterval(2 * week), now: now), 0)
        XCTAssertNil(AgentsWidget.onTrack(now, now: now))
        let reading = AgentsWidget.reading(AgentSummary(agents: []), weekly: .at(percent: 9, resets: now.addingTimeInterval(week * 0.97)), now: now)
        XCTAssertTrue(reading.rows.contains(Row("Claude week", "9%, on track 3%", fraction: 0.09)))
    }

    func testTheBarAndThePanel() throws {
        try write("{\"o\":1206469}\n")
        let board = TokenScore.count(folder: folder, cache: &cache, context: SampleContext(reason: .tick, now: Date(), lowPower: false, lookupAllowed: false),
                                     names: [:], now: calendar.date(from: DateComponents(year: 2031, month: 3, day: 10, hour: 12))!, calendar: calendar).board
        let agent = AgentEntry(id: "a", name: "n", state: .working)
        let reading = AgentsWidget.reading(AgentSummary(agents: [agent]), weekly: .at(percent: 9, resets: Date()), score: 1_206_469, board: board)
        XCTAssertEqual(reading.lines, [Line("1 · 9% · 1.206M")])
        XCTAssertTrue(reading.rows.contains(Row("Token score", "1,206,469 · 100% counted")))
        XCTAssertEqual(AgentsWidget.reading(AgentSummary(agents: [agent]), weekly: .notSetUp).lines, [Line("1")])
        XCTAssertEqual(AgentsWidget.reading(AgentSummary(agents: []), weekly: .notSetUp, score: 5).lines, [])
    }
}
