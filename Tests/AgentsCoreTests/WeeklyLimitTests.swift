// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

/// All numbers here are made up.
final class WeeklyLimitTests: XCTestCase {
    private var folder: URL!
    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("week-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func draw(_ id: String, _ at: Double, percent: Double, cost: Double, tool: String = "claude") {
        SessionStore(folder: folder).record(SessionFile(tool: tool, folder: "kite", reading: UsageReading(
            at: at, sessionID: id, costUSD: cost, weeklyPercent: percent, resetsAt: 1000)))
    }
    private func shown() -> WeeklyLimit {
        var cache = WeeklyLimit.Cache()
        return .read(folder: folder, cache: &cache, now: Date(timeIntervalSince1970: 100))
    }
    private func at(_ percent: Double) -> WeeklyLimit { .at(percent: percent, resets: Date(timeIntervalSince1970: 1000)) }

    func testAnIdleRedrawNeverWinsOverAFreshReading() {
        draw("idle", 1, percent: 92, cost: 5)
        draw("busy", 2, percent: 70, cost: 1)
        XCTAssertEqual(shown(), at(70), "neither is proven")
        draw("busy", 3, percent: 71, cost: 2)
        draw("idle", 4, percent: 92, cost: 5)
        draw("new", 5, percent: 92, cost: 0)
        draw("google", 6, percent: 10, cost: 1, tool: "antigravity")
        XCTAssertEqual(shown(), at(71))
    }

    func testAFileFromBeforeDoesNotBringTheOldFigureBack() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"tool":"claude","folder":"kite","reading":{"at":90,"sessionID":"idle","costUSD":5,"weeklyPercent":92,"resetsAt":1000}}"#.utf8)
            .write(to: folder.appendingPathComponent("claude-idle.json"))
        draw("busy", 2, percent: 70, cost: 1)
        draw("busy", 3, percent: 70, cost: 2)
        draw("idle", 95, percent: 92, cost: 5)
        XCTAssertEqual(shown(), at(70))
    }

    /// The readings of 2027-01-01, limit fields only: two single sessions said less while all others said 59.
    func testAResumedSessionDoesNotTakeTheWeekDown() {
        let end = 1_799_276_400.0
        func say(_ id: String, _ at: Double, _ percent: Double, cost: Double, resets: Double? = nil) {
            SessionStore(folder: folder).record(SessionFile(tool: "claude", folder: "kite", reading: UsageReading(
                at: at, sessionID: id, costUSD: cost, weeklyPercent: percent, resetsAt: resets ?? end)))
        }
        func week() -> Double? {
            var cache = WeeklyLimit.Cache()
            guard case .at(let percent, _) = WeeklyLimit.read(folder: folder, cache: &cache,
                                                               now: Date(timeIntervalSince1970: 1_798_820_000)) else { return nil }
            return percent
        }
        for id in ["others", "a", "b"] { say(id, 1_798_811_000, 59, cost: 1) } // first sight, proves nothing
        say("others", 1_798_812_011, 59, cost: 2)
        say("a", 1_798_812_179, 48, cost: 2) // 08:02:59
        say("a", 1_798_812_183, 48, cost: 3)
        XCTAssertEqual(week(), 59)
        say("a", 1_798_812_186, 59, cost: 4)
        say("b", 1_798_812_825, 42, cost: 2) // 08:13:45
        XCTAssertEqual(week(), 59)
        say("b", 1_798_812_827, 59, cost: 3)
        XCTAssertEqual(week(), 59)
        // A correction: one session alone is not believed, two for ten minutes are.
        say("a", 1_798_813_000, 40, cost: 5)
        say("a", 1_798_813_700, 40, cost: 6)
        XCTAssertEqual(week(), 59)
        say("b", 1_798_813_701, 41, cost: 4)
        XCTAssertEqual(week(), 59, "the second has only just said so")
        say("a", 1_798_814_302, 41, cost: 7)
        XCTAssertEqual(week(), 41)
        say("a", 1_798_814_400, 2, cost: 8, resets: end + 7 * 86400)
        XCTAssertEqual(week(), 2, "a new week")
    }
}
