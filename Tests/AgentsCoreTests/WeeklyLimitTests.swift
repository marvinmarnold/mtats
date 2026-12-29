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

    func testARealDropBecomesTheNewBaseline() {
        func r(_ at: Double, _ cost: Double, _ percent: Double, heard: Double? = nil) -> UsageReading {
            var r = UsageReading(at: at, sessionID: "a", costUSD: cost, weeklyPercent: percent, resetsAt: 1000)
            r.limitAt = heard ?? at
            return r
        }
        let shares = LimitShare.split([r(1, 0, 92), r(2, 1, 70), r(3, 1, 92, heard: 1), r(4, 2, 72)])
        XCTAssertEqual(shares.points, ["a": 2])
        XCTAssertEqual(shares.other, 0)
    }
}
