// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import NetworkCore

final class NetworkWidgetTests: XCTestCase {
    private var counters: Counters = ["en0": (0, 0), "utun3": (0, 0)]
    private var reads = 0, namings = 0

    private func widget() -> NetworkWidget {
        NetworkWidget(read: { self.reads += 1; return ("192.0.2.10", self.counters) },
                      names: { self.namings += 1; return ["en0": "Wi-Fi", "en7": "Ethernet"] },
                      fetch: { _, _ in XCTFail("no test here asks for the address") })
    }

    private func context(_ reason: SampleContext.Reason = .tick, at seconds: TimeInterval, lookup: Bool = false) -> SampleContext {
        SampleContext(reason: reason, now: Date(timeIntervalSinceReferenceDate: seconds), lowPower: false, lookupAllowed: lookup)
    }

    func test_firstCall_handsOverNothingSampledYet() {
        let reading = widget().sample(context(at: 0))
        XCTAssertEqual(reading?.lines, [Line("  0.0 B/s  ", icon: "mtats.down"), Line("  0.0 B/s  ", icon: "mtats.up")])
        XCTAssertEqual(reading?.rows, [Row("", "Waiting for data…")])
        XCTAssertEqual(reading?.severity, .normal)
        XCTAssertNil(reading?.load)
    }

    func test_panelOpenedCall_returnsNil_andLeavesTheBaselineAlone() {
        let widget = widget()
        _ = widget.sample(context(at: 0))
        counters = ["en0": (4096, 0)]
        XCTAssertNil(widget.sample(context(.panelOpened, at: 1)))
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(widget.sample(context(at: 2))?.lines.first?.text, "  2.0 KB/s ")
    }

    func test_interfaceRows_carryTheSystemsNames_andLeaveOutTheUnnamed() {
        let widget = widget()
        _ = widget.sample(context(at: 0))
        let rows = widget.sample(context(at: 1))?.rows ?? []
        XCTAssertEqual(rows.map(\.label), ["Download", "Upload", "Local IP", "Public IP", "Wi-Fi"])
    }

    /// Names are read at the first call and when a panel opens, never on a later tick.
    func test_names_areReadAtTheFirstCallAndWhenAPanelOpensOnly() {
        let widget = widget()
        for second in 0..<10 { _ = widget.sample(context(at: TimeInterval(second))) }
        XCTAssertEqual(namings, 1)
        _ = widget.sample(context(.panelOpened, at: 10))
        XCTAssertEqual(namings, 2)
    }

    func test_total_countsEveryInterfaceButLoopback_namedOrNot() {
        let widget = widget()
        _ = widget.sample(context(at: 0))
        counters = ["en0": (100, 10), "utun3": (200, 20)]
        let reading = widget.sample(context(at: 1))
        XCTAssertEqual(reading?.lines.map(\.text), ["300.0 B/s  ", " 30.0 B/s  "])
        XCTAssertEqual(reading?.rows.last, Row("Wi-Fi", "110.0 B/s  "))
    }
}
