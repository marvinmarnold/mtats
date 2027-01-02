// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import mtats

/// The store's one clock. Nothing waits for a real timer: a test fires it and posts the system's own notices.
final class WidgetStoreClockTests: XCTestCase {
    private func running(_ widget: CountingWidget = CountingWidget()) -> StoreFixture {
        let fixture = StoreFixture(self)
        _ = fixture.store.add(widget)
        return fixture
    }

    func test_clock_stopsOnDisplaySleep_andStartsOnWake() {
        let fixture = running()
        XCTAssertNotNil(fixture.store.timer)
        let clock = fixture.store.timer
        fixture.postSleep()
        XCTAssertNil(fixture.store.timer)
        XCTAssertEqual(clock?.isValid, false)
        fixture.postWake()
        XCTAssertEqual(fixture.store.timer?.isValid, true)
    }

    func test_clock_runsAtFiveSecondsInLowPowerMode_whateverTheSpeed() {
        for speed in [0.5, 1, 2] {
            let fixture = running()
            fixture.settings.refreshInterval = speed
            fixture.store.settingsChanged()
            fixture.setLowPower(true)
            XCTAssertEqual(fixture.store.timer?.timeInterval, 5, "speed \(speed)")
        }
    }

    func test_clock_returnsToTheSpeed_whenLowPowerModeEnds() {
        let fixture = running()
        fixture.settings.refreshInterval = 2
        fixture.store.settingsChanged()
        fixture.setLowPower(true)
        fixture.setLowPower(false)
        XCTAssertEqual(fixture.store.timer?.timeInterval, 2)
    }

    func test_clock_followsAChangeOfSpeed() {
        let fixture = running()
        XCTAssertEqual(fixture.store.timer?.timeInterval, 2)
        for speed in [1.0, 5] {
            fixture.settings.refreshInterval = speed
            fixture.store.settingsChanged()
            XCTAssertEqual(fixture.store.timer?.timeInterval, speed)
        }
    }

    func test_clock_toleranceIsATenthOfItsInterval() {
        let fixture = running()
        fixture.settings.refreshInterval = 2
        fixture.store.settingsChanged()
        XCTAssertEqual(fixture.store.timer?.tolerance ?? 0, 0.2, accuracy: 0.0001)
        fixture.setLowPower(true)
        XCTAssertEqual(fixture.store.timer?.tolerance ?? 0, 0.5, accuracy: 0.0001)
    }

    func test_clock_isAbsent_withNoEnabledWidgetItSamples() {
        let fixture = StoreFixture(self)
        XCTAssertNil(fixture.store.timer)
        _ = fixture.store.add(CountingWidget("pushed", .pushed))
        XCTAssertNil(fixture.store.timer)
        _ = fixture.store.add(CountingWidget("slow", .slow))
        XCTAssertNotNil(fixture.store.timer)
        fixture.settings.setEnabled(false, widgetID: "slow")
        fixture.store.settingsChanged()
        XCTAssertNil(fixture.store.timer)
    }

    private func untilNextTick(_ fixture: StoreFixture) -> TimeInterval {
        fixture.store.timer?.fireDate.timeIntervalSinceNow ?? .infinity
    }

    func test_switchingAWidgetOn_setsTheNextTickHalfASecondAway() {
        let fixture = running()
        XCTAssertLessThanOrEqual(untilNextTick(fixture), 0.5)
        XCTAssertEqual(fixture.store.tickCount, 0)
    }

    func test_openingThePanel_setsTheNextTickSevenTenthsAway() {
        let fixture = running()
        fixture.settings.refreshInterval = 5
        fixture.store.settingsChanged()
        XCTAssertGreaterThan(untilNextTick(fixture), 1)
        fixture.store.panel(isOpen: true)
        XCTAssertLessThanOrEqual(untilNextTick(fixture), 0.7)
        XCTAssertEqual(fixture.store.tickCount, 0)
    }

    func test_closing_orSwitchingNothingSampledOn_doesNotMoveTheNextTick() {
        let fixture = running()
        fixture.settings.refreshInterval = 5
        fixture.store.settingsChanged()
        let next = fixture.store.timer?.fireDate
        fixture.store.panel(isOpen: false)
        fixture.store.settingsChanged()
        _ = fixture.store.add(CountingWidget("pushed", .pushed))
        XCTAssertEqual(fixture.store.timer?.fireDate, next)
    }

    func test_tickCount_risesByOneOnEachFiring_andOnNothingElse() {
        let fixture = running()
        XCTAssertEqual(fixture.store.tickCount, 0, "the call at switch-on is not a tick")
        fixture.store.tick()
        fixture.store.tick()
        XCTAssertEqual(fixture.store.tickCount, 2)
        fixture.store.panel(isOpen: true)
        fixture.settings.setEnabled(false, widgetID: "a")
        fixture.store.settingsChanged()
        fixture.settings.setEnabled(true, widgetID: "a")
        fixture.store.settingsChanged()
        fixture.postSleep()
        fixture.store.tick()
        fixture.postWake()
        XCTAssertEqual(fixture.store.tickCount, 2)
    }
}
