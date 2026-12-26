// SPDX-License-Identifier: MIT
import Darwin
import MTatsPluginKit
import XCTest
@testable import CPUCore

/// The widget's calls, on counters the test gives.
final class CPUWidgetTests: XCTestCase {
    private func ticks(busy: UInt32, idle: UInt32) -> [host_cpu_load_info] {
        var info = host_cpu_load_info()
        info.cpu_ticks = (busy, 0, idle, 0)
        return [info]
    }

    private func context(_ reason: SampleContext.Reason) -> SampleContext {
        SampleContext(reason: reason, now: Date(), lowPower: false, lookupAllowed: true)
    }

    func test_firstCall_handsOverNothingSampledYet() {
        let widget = CPUWidget(read: { [unowned self] in ticks(busy: 10, idle: 10) })
        XCTAssertEqual(widget.sample(context(.tick)),
                       Reading(lines: [Line("  0%")], rows: [Row("", "Waiting for data…")]))
    }

    func test_panelOpenedCall_returnsNil_andTheNextFigureCoversTheWholeInterval() {
        var counters = ticks(busy: 0, idle: 0)
        let widget = CPUWidget(read: { counters })
        _ = widget.sample(context(.tick))
        counters = ticks(busy: 300, idle: 0)
        XCTAssertNil(widget.sample(context(.panelOpened)))
        counters = ticks(busy: 300, idle: 700)
        XCTAssertEqual(widget.sample(context(.tick))?.lines, [Line(" 30%")])
    }

    func test_failedRead_returnsNil_andKeepsTheBaseline() {
        var counters: [host_cpu_load_info]? = ticks(busy: 0, idle: 0)
        let widget = CPUWidget(read: { counters })
        _ = widget.sample(context(.tick))
        counters = nil
        XCTAssertNil(widget.sample(context(.tick)))
        counters = ticks(busy: 1, idle: 1)
        XCTAssertEqual(widget.sample(context(.tick))?.lines, [Line(" 50%")])
    }
}
