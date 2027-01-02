// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import BatteryCore

final class BatteryGoldenTests: XCTestCase {
    func test_everyCaseShowsWhatItsFileSays() throws {
        try checkGolden("battery", atLeast: 6, inputKeys: [
            "percent", "charging", "charged", "on_adapter", "minutes", "health", "cycles", "adapter_watts",
        ], show: show)
    }

    /// What the widget hands over for one case.
    private func show(_ file: [String: Any]) throws -> Reading {
        let input: [String: Any] = try entry(file, "input")
        var battery = Battery(percent: try entry(input, "percent"))
        battery.isCharging = try entry(input, "charging")
        battery.isCharged = try entry(input, "charged")
        battery.onAdapter = try entry(input, "on_adapter")
        battery.minutes = try optional(input, "minutes")
        battery.health = try optional(input, "health")
        battery.cycles = try optional(input, "cycles")
        battery.adapterWatts = try optional(input, "adapter_watts")
        return BatteryWidget.reading(battery)
    }
}
