// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import RAMCore

/// The widget's calls, on figures the test gives.
final class RAMWidgetTests: XCTestCase {
    private func context(_ reason: SampleContext.Reason) -> SampleContext {
        SampleContext(reason: reason, now: Date(), lowPower: false, lookupAllowed: true)
    }

    /// The golden data holds texts alone, so what draws the tint and the bar is held here.
    func test_panelOpenedCall_returnsAReading() {
        var wired: UInt64 = 80
        let widget = RAMWidget(read: {
            RAMSnapshot(wiredBytes: wired, activeBytes: 0, inactiveBytes: 0, compressedBytes: 0, freeBytes: 0, totalBytes: 100)
        })
        let reading = widget.sample(context(.panelOpened))
        XCTAssertEqual(reading?.lines, [Line(" 80%")])
        XCTAssertEqual(reading?.severity, .warning)
        XCTAssertEqual(reading?.load, 0.8)
        XCTAssertEqual(reading?.rows.map(\.fraction), [0.8, nil, nil, nil, nil, nil])
        wired = 90
        XCTAssertEqual(widget.sample(context(.panelOpened))?.severity, .critical, "every call measures")
    }

    func test_noFigures_handsOverNothingSampledYet() {
        XCTAssertEqual(RAMWidget(read: { nil }).sample(context(.tick)),
                       Reading(lines: [Line("  0%")], rows: [Row("", "Waiting for data…")]))
    }

    func test_memoryWidget_keepsTheIdRam_andIsNamedMemory() {
        XCTAssertEqual(RAMWidget().id, "ram")
        XCTAssertEqual(RAMWidget().displayName, "Memory")
    }
}
