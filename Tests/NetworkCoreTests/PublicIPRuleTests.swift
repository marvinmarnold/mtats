// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import NetworkCore

/// The real widget with a fetch that is counted and answered by the test: no socket is opened.
final class PublicIPRuleTests: XCTestCase {
    private var answers: [(String?) -> Void] = []
    private var asked: [String] = []
    private var attempts: Int { answers.count }
    private var now = Date(timeIntervalSinceReferenceDate: 0)
    private var lookup = true
    private var lowPower = false
    private lazy var widget = NetworkWidget(read: { (nil, [:]) }, names: { [:] }, fetch: {
        self.asked.append($0)
        self.answers.append($1)
    })

    private func call(_ reason: SampleContext.Reason) -> Reading? {
        widget.sample(SampleContext(reason: reason, now: now, lowPower: lowPower, lookupAllowed: lookup))
    }
    private func open(after seconds: TimeInterval = 0) {
        now += seconds
        _ = call(.panelOpened)
    }
    /// The Public IP row of a tick's reading.
    private func shown() -> String? {
        now += 1
        return call(.tick)?.rows.first { $0.label == "Public IP" }?.value
    }

    func test_noFetch_in1000Ticks_withPanelsClosed() {
        for _ in 0..<1000 { _ = shown() }
        XCTAssertEqual(attempts, 0)
    }

    func test_oneFetch_whenAPanelOpens_onAValueOlderThanFiveMinutes() {
        open()
        answers[0]("192.0.2.1")
        open(after: 300)
        XCTAssertEqual(attempts, 2)
    }

    func test_noFetch_whenItOpensAgainInsideFiveMinutes_aFailedAttemptIncluded() {
        open()
        answers[0](nil)
        open(after: 299)
        XCTAssertEqual(attempts, 1)
        open(after: 1)
        XCTAssertEqual(attempts, 2)
    }

    func test_failedAttempt_startsNothingByItself_andTheNextAsksTheOtherService() {
        open()
        answers[0](nil)
        for _ in 0..<400 { _ = shown() }
        XCTAssertEqual(attempts, 1)
        open()
        answers[1]("192.0.2.1")
        open(after: 300)
        answers[2](nil)
        open(after: 300)
        XCTAssertNotEqual(asked[1], asked[0])
        XCTAssertEqual(asked[2], asked[1], "one that answered is asked again")
        XCTAssertEqual(asked[3], asked[0])
    }

    func test_noFetch_inLowPowerMode() {
        lowPower = true
        open()
        XCTAssertEqual(attempts, 0)
    }

    func test_noFetch_withTheLookupOff() {
        lookup = false
        open()
        XCTAssertEqual(attempts, 0)
    }

    func test_fetchedAddress_isInTheNextReading() {
        _ = shown()
        XCTAssertEqual(shown(), "unavailable")
        open()
        answers[0]("192.0.2.1")
        XCTAssertEqual(shown(), "192.0.2.1")
    }

    func test_firstCallWithTheLookupOff_forgetsTheAddress_andDropsAnAnswerInFlight() {
        _ = shown()
        open()
        answers[0]("192.0.2.1")
        lookup = false
        XCTAssertEqual(shown(), "lookup off")
        lookup = true
        XCTAssertEqual(shown(), "unavailable", "forgotten")
        open()
        lookup = false
        _ = shown()
        lookup = true
        answers[1]("192.0.2.2")
        XCTAssertEqual(shown(), "unavailable", "asked before the switch went off")
    }

    func test_oneFetch_atTheNextOpening_afterOffATickAndOn() {
        open()
        lookup = false
        _ = shown()
        lookup = true
        open()
        XCTAssertEqual(attempts, 2)
    }

    func test_noFetch_insideFiveMinutes_ifNoCallFellWhileOff() {
        open()
        lookup = false
        lookup = true
        open(after: 1)
        XCTAssertEqual(attempts, 1)
    }
}
