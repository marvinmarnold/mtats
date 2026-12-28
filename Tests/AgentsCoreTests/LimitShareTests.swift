// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

/// All numbers here are made up.
final class LimitShareTests: XCTestCase {
    private let week = 1_000_000.0

    private func r(_ at: Double, _ id: String, cost: Double? = nil, tokens: Int? = nil, pct: Double? = nil, resets: Double? = nil,
                   key: String? = nil) -> UsageReading {
        UsageReading(at: at, sessionID: id, key: key, costUSD: cost, tokens: tokens, weeklyPercent: pct,
                     resetsAt: pct == nil ? nil : resets ?? week)
    }
    /// Both sessions seen at zero cost, with the account at 10%.
    private var start: [UsageReading] { [r(1, "a", cost: 0, tokens: 0, pct: 10), r(2, "b", cost: 0, tokens: 0, pct: 10)] }
    private var busy: UsageReading { UsageReading(at: 3.5, sessionID: "", unmetered: true) }

    func testARiseIsSplitByCost() {
        let s = LimitShare.split(start + [r(3, "a", cost: 3, pct: 10), r(4, "b", cost: 1, pct: 12)])
        XCTAssertEqual(s.points, ["a": 1.5, "b": 0.5])
        XCTAssertEqual(s.other, 0)
        XCTAssertTrue(s.unsplit.isEmpty)
    }

    func testARiseIsHeldUntilItShows() {
        let held = LimitShare.split(start + [r(3, "a", cost: 1, pct: 10)])
        XCTAssertNil(held.points["a"], "not known, never zero")
        XCTAssertEqual(held.unsplit, ["a"])
        let shown = LimitShare.split(start + [r(3, "a", cost: 1, pct: 10), r(4, "a", cost: 2, pct: 10), r(5, "b", cost: 2, pct: 11)])
        XCTAssertEqual(shown.points, ["a": 0.5, "b": 0.5])
    }

    func testTheRemainderStaysUnsplit() {
        let s = LimitShare.split(start + [r(3, "a", cost: 1, pct: 11), r(4, "b", cost: 1, pct: 11)])
        XCTAssertEqual(s.points, ["a": 1])
        XCTAssertEqual(s.unsplit, ["b"])
    }

    func testAResetStartsAgain() {
        let next = week + 604_800
        let s = LimitShare.split(start + [
            r(3, "a", cost: 1, pct: 11), r(4, "b", cost: 5, pct: 11),
            r(5, "a", cost: 2, pct: 1, resets: next), r(6, "a", cost: 3, pct: 3, resets: next),
        ])
        XCTAssertEqual(s.points, ["a": 3], "b's unsplit cost does not follow into the new window")
        XCTAssertEqual(s.other, 1, "what the new window already had is nobody's")
    }

    func testAnOldWindowAndAnOlderFigureAreIgnored() {
        let s = LimitShare.split(start + [r(3, "a", cost: 1, pct: 12), r(4, "b", cost: 1, pct: 90, resets: week - 604_800),
                                          r(5, "b", cost: 2, pct: 10), r(6, "a", cost: 2, pct: 13)])
        XCTAssertEqual(s.points, ["a": 2 + 1.0 / 3, "b": 2.0 / 3])
    }

    func testAReadingAfterItsResetIsStale() {
        let s = LimitShare.split([r(1, "a", cost: 0, pct: 10, resets: 2), r(3, "a", cost: 4, pct: 40, resets: 2)])
        XCTAssertNil(s.points["a"])
        XCTAssertEqual(s.other, 0)
    }

    func testNoPercentGivesNotKnown() {
        let s = LimitShare.split([r(1, "a", cost: 0), r(2, "a", cost: 9)])
        XCTAssertTrue(s.points.isEmpty)
        XCTAssertEqual(s.unsplit, ["a"])
    }

    func testARiseNobodyPaidForIsOtherUse() {
        let s = LimitShare.split(start + [r(3, "a", cost: 0, pct: 15)])
        XCTAssertTrue(s.points.isEmpty)
        XCTAssertEqual(s.other, 5)
    }

    func testABusySessionWithoutAStatusLineKeepsTheRiseFromKnownOnes() {
        let s = LimitShare.split(start + [r(3, "a", cost: 1, pct: 10), busy, r(4, "a", cost: 1, pct: 14)])
        XCTAssertTrue(s.points.isEmpty)
        XCTAssertEqual(s.other, 4)
    }

    func testWithAUsualPriceAKnownSessionGetsWhatItsCostBuys() {
        // Five clean rises at 2 dollars a point, then 2 dollars beside a busy unknown session and a rise of 4.
        var all = start
        for i in 1...5 { all.append(r(Double(10 + i), "a", cost: Double(2 * i), pct: Double(10 + i))) }
        all.append(UsageReading(at: 20, sessionID: "", unmetered: true))
        all.append(r(21, "a", cost: 12, pct: 19))
        let s = LimitShare.split(all)
        XCTAssertEqual(s.points["a"], 6)
        XCTAssertEqual(s.other, 3)
    }

    func testTokensStandInWhenOneSessionHasNoCost() {
        let s = LimitShare.split([r(1, "a", cost: 0, tokens: 0, pct: 10), r(2, "b", tokens: 0, pct: 10),
                                  r(3, "a", cost: 9, tokens: 100, pct: 10), r(4, "b", tokens: 300, pct: 14)])
        XCTAssertEqual(s.points, ["a": 1, "b": 3])
    }

    func testACounterSeenFirstIsABaselineAndOneThatFellStartedAgain() {
        let s = LimitShare.split(start + [r(3, "c", cost: 50, pct: 10), r(4, "a", cost: 4, pct: 10), r(5, "a", cost: 1, pct: 12)])
        XCTAssertNil(s.points["c"], "cost from before the helper was there is not this rise's")
        XCTAssertEqual(s.points["a"], 2)
    }

    func testTwoSessionIDsOfOneProcessAreOneOwner() {
        let s = LimitShare.split(start + [r(3, "c", cost: 0, key: "7-1"), r(4, "c", cost: 1, key: "7-1"),
                                          r(5, "d", cost: 0, key: "7-1"), r(6, "d", cost: 1, pct: 12, key: "7-1")])
        XCTAssertEqual(s.points, ["7-1": 2])
    }
}
