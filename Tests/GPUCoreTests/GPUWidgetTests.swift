// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import GPUCore

/// The widget's calls, on a figure the test gives.
final class GPUWidgetTests: XCTestCase {
    private func context(_ reason: SampleContext.Reason) -> SampleContext {
        SampleContext(reason: reason, now: Date(), lowPower: false, lookupAllowed: true)
    }

    func test_panelOpenedCall_returnsAReading() {
        var figure = 0.25
        let widget = GPUWidget(read: { figure })
        XCTAssertEqual(widget.sample(context(.panelOpened))?.lines, [Line(" 25%")])
        figure = 0.5
        XCTAssertEqual(widget.sample(context(.panelOpened))?.lines, [Line(" 50%")], "every call measures")
    }

    func test_withoutCounters_givesItsDashAndItsTwoNotes() {
        let reading = GPUWidget(read: { nil }).sample(context(.tick))
        XCTAssertEqual(reading?.lines, [Line("  — ")])
        XCTAssertEqual(reading?.rows.map(\.label), ["", ""])
        XCTAssertEqual(reading?.rows.first?.value, "Not reported on this Mac.")
        XCTAssertNil(reading?.load)
    }

    func test_gpu_isAlwaysNormal_andItsRowHasNoBar() {
        for figure in [nil, 0.0, 0.8, 1.0] {
            let reading = GPUWidget.reading(utilization: figure)
            XCTAssertEqual(reading.severity, .normal)
            XCTAssertTrue(reading.rows.allSatisfy { $0.fraction == nil })
            XCTAssertEqual(reading.load, figure)
        }
    }
}
