// SPDX-License-Identifier: MIT
import IOKit.ps
import MTatsPluginKit
import XCTest
@testable import BatteryCore

final class BatteryWidgetTests: XCTestCase {
    private func value(_ label: String, _ battery: Battery) -> String? {
        BatteryWidget.reading(battery).rows.first { $0.label == label }?.value
    }

    func testCharging() {
        let battery = Battery(percent: 40, isCharging: true, onAdapter: true, minutes: 75, adapterWatts: 96)
        XCTAssertEqual(value("State", battery), "Charging")
        XCTAssertEqual(value("Time to full", battery), "1 h 15 min")
        XCTAssertEqual(value("Power adapter", battery), "96 W")
    }

    func testFullAndOnBattery() {
        let full = Battery(percent: 100, isCharged: true, onAdapter: true)
        XCTAssertEqual(value("State", full), "Charged")
        XCTAssertNil(value("Time left", full))
        let low = Battery(percent: 8)
        XCTAssertEqual(value("State", low), "On battery")
        XCTAssertEqual(value("Time left", low), "Calculating…")
        XCTAssertEqual(BatteryWidget.reading(low).severity, .critical)
    }

    func testNoBattery() {
        XCTAssertNil(PowerSources.battery(from: [kIOPSTypeKey: "UPS", kIOPSCurrentCapacityKey: 50, kIOPSMaxCapacityKey: 100],
                                          adapter: nil, cycles: nil))
    }

    func testATickReadsOnlyAfterAnEvent() {
        var reads = 0, event: (() -> Void)?
        let widget = BatteryWidget(read: { reads += 1; return Battery(percent: 50) }, watch: { event = $0; return 1 })
        let tick = SampleContext(reason: .tick, now: Date(), lowPower: false, lookupAllowed: false)
        XCTAssertNotNil(widget.sample(tick))
        XCTAssertNil(widget.sample(tick))
        event?()
        XCTAssertNotNil(widget.sample(tick))
        XCTAssertEqual(reads, 2)
    }
}
