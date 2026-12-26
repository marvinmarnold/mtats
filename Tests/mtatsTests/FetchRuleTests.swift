// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import mtats

/// Network's rule, to the letter, in a stand-in: the real widget has to pass the same list.
private final class FetchingStandIn: MTatsWidget {
    let id = "network", displayName = "Network"
    let icon: String? = nil
    private(set) var attempts = 0
    private var lastAttempt: Date?
    private var address: String?

    func sample(_ context: SampleContext) -> Reading? {
        if !context.lookupAllowed { (address, lastAttempt) = (nil, nil) }
        if context.mayFetch, lastAttempt.map({ context.now.timeIntervalSince($0) >= 300 }) ?? true {
            lastAttempt = context.now
            attempts += 1
            address = "192.0.2.1"
        }
        return Reading(lines: [Line("0")], rows: [Row("Public IP", address ?? "lookup off")])
    }
}

final class FetchRuleTests: XCTestCase {
    private var fixture: StoreFixture!
    private var standIn: FetchingStandIn!

    override func setUp() {
        fixture = StoreFixture(self)
        fixture.settings.publicIPLookupEnabled = true
        standIn = FetchingStandIn()
        _ = fixture.store.add(standIn)
    }

    private func open(after seconds: TimeInterval = 0) {
        fixture.now += seconds
        fixture.store.panel("network", isOpen: true)
        fixture.store.panel("network", isOpen: false)
    }

    private func setLookup(_ on: Bool) {
        fixture.settings.publicIPLookupEnabled = on
        fixture.store.settingsChanged()
    }

    func test_mayFetch_isTrueInOneOfItsEightCases() {
        var allowed: [String] = []
        for reason in [SampleContext.Reason.tick, .panelOpened] {
            for lowPower in [false, true] {
                for lookupAllowed in [false, true] {
                    let context = SampleContext(reason: reason, now: Date(), lowPower: lowPower, lookupAllowed: lookupAllowed)
                    if context.mayFetch { allowed.append("\(reason) lowPower \(lowPower) lookup \(lookupAllowed)") }
                }
            }
        }
        XCTAssertEqual(allowed, ["panelOpened lowPower false lookup true"])
    }

    func test_standIn_makesNoAttemptIn1000Ticks_withTheLookupOn() {
        for _ in 0..<1000 {
            fixture.now += 1
            fixture.store.tick()
        }
        XCTAssertEqual(fixture.store.tickCount, 1000)
        XCTAssertEqual(standIn.attempts, 0)
    }

    func test_standIn_attemptsOnce_whenItsPanelOpens() {
        open()
        XCTAssertEqual(standIn.attempts, 1)
    }

    func test_standIn_noAttemptInsideFiveMinutes_andOneAfterThem() {
        open()
        open(after: 299)
        XCTAssertEqual(standIn.attempts, 1)
        open(after: 1)
        XCTAssertEqual(standIn.attempts, 2)
    }

    func test_standIn_noAttemptInLowPowerMode_orWithTheLookupOff() {
        fixture.setLowPower(true)
        open()
        XCTAssertEqual(standIn.attempts, 0)
        fixture.setLowPower(false)
        setLookup(false)
        open()
        XCTAssertEqual(standIn.attempts, 0)
    }

    func test_standIn_attemptsAtTheNextOpening_afterOffATickAndOn() {
        open()
        setLookup(false)
        fixture.store.tick()
        setLookup(true)
        open(after: 1)
        XCTAssertEqual(standIn.attempts, 2)
    }

    func test_standIn_noAttemptInsideFiveMinutes_ifNoCallFellWhileOff() {
        open()
        setLookup(false)
        setLookup(true)
        open(after: 1)
        XCTAssertEqual(standIn.attempts, 1)
    }
}
