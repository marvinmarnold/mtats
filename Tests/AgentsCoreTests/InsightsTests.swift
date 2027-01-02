// SPDX-License-Identifier: MIT
import XCTest
@testable import AgentsCore

/// All numbers here are made up.
final class InsightsTests: XCTestCase {
    private let now = 2_000_000.0
    private var folder: URL!
    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("insights-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func line(_ session: Int, model: String = "claude-sonnet-5-6", ago: Double = 60, more: String = "") -> String {
        #"{"t":\#(Int(now - ago)),"s":"s\#(session)","m":"\#(model)","i":100,"o":1000,"w":900,"h":0,"r":9000\#(more)}"#
    }
    private func turns(_ lines: [String]) -> [Insights.Turn] { lines.compactMap { Insights.Turn(Data($0.utf8)) } }

    func testPrices() {
        XCTAssertEqual(ModelPrice.of("claude-sonnet-5-6"), ModelPrice(input: 2, output: 10, cacheRead: 0.1))
        XCTAssertEqual(ModelPrice.of("claude-haiku-4-5-20251001")?.cacheWrite1h, 2)
        XCTAssertEqual(ModelPrice.of("claude-haiku-5-5", prompt: 200_000)?.input, 0.5)
        XCTAssertNil(ModelPrice.of("claude-sonnet-9"))
    }

    func testOldAndNewLinesAndBadOnes() {
        let read = turns([line(1), line(2, more: #","a":"scout","ok":1"#), "{", #"{"t":1}"#])
        XCTAssertEqual(read.map(\.kind), [nil, "scout"])
        XCTAssertEqual(read.map(\.committed), [false, true])
    }

    func testAboveItsRole() {
        let dear = turns((0..<60).map { line($0, model: "claude-opus-5-6", more: $0 < 20 ? #","a":"scout""# : "") })
        let said = Insights.of(dear, now: now, roles: ["scout": "claude-haiku-5-5"]).last
        XCTAssertEqual(said?.label, "Above its role's model")
        XCTAssertEqual(said?.value.hasPrefix("scout on Opus 5.6, 20 turns, est. $"), true)
        for roles in [["scout": "claude-opus-5-6"], ["scout": "unknown"], [:]] {
            XCTAssertNotEqual(Insights.of(dear, now: now, roles: roles).last?.label, "Above its role's model")
        }
    }

    func testTooLittleSaysNothing() {
        XCTAssertEqual(Insights.of(turns((0..<29).map { line($0) }), now: now), [])
    }

    func testCacheShareAndSessionCost() {
        let items = Insights.of(turns((0..<60).map { line($0) }), now: now)
        XCTAssertEqual(items.map(\.value), ["Sonnet 5.6 90%", "quick $0.01"])
    }

    func testKindsCommitsAndTrend() {
        let recent = (0..<30).map { line($0, more: #","a":"worker""# + ($0 < 15 ? #","ok":1"# : "")) }
        let before = (30..<60).map { line($0, model: "claude-opus-5-6", ago: 13.5 * 86400) }
        let items = Insights.of(turns(recent + before), now: now)
        XCTAssertEqual(items.map(\.label), ["Read from cache", "Est. per session", "Helper turns", "Sessions with a commit", "This week"])
        XCTAssertEqual(items[3].value, "worker 50% of 30")
        XCTAssertEqual(items[4].value, "Sonnet 5.6 100% of turns, 0% the week before")
    }

    func testReadsTheLastFifteenDayFilesOnly() throws {
        func write(_ day: Int, _ lines: [String]) throws {
            try (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent(String(format: "usage-2027-01-%02d.jsonl", day)),
                                                             atomically: true, encoding: .utf8)
        }
        try write(1, (0..<40).map { line($0) })
        for day in 2...16 { try write(day, []) }
        var cache = Insights.Cache()
        XCTAssertEqual(Insights.read(folder: folder, cache: &cache, now: Date(timeIntervalSince1970: now)), [])
        try write(16, (0..<40).map { line($0) })
        XCTAssertEqual(Insights.read(folder: folder, cache: &cache, now: Date(timeIntervalSince1970: now)).count, 2)
    }
}
