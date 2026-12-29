// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import DiskCore

final class DiskWidgetTests: XCTestCase {
    private func context(_ seconds: TimeInterval, _ reason: SampleContext.Reason = .tick, open: Bool = false) -> SampleContext {
        SampleContext(reason: reason, now: Date(timeIntervalSince1970: seconds), lowPower: false, lookupAllowed: false, panelOpen: open)
    }

    func testRatesOverAnInterval() {
        let rates = Disks.rates(previous: [1: DiskBytes(read: 1000, written: 0)],
                                current: [1: DiskBytes(read: 3000, written: 500)], seconds: 2)
        XCTAssertEqual(rates.read, 1000)
        XCTAssertEqual(rates.written, 250)
    }

    func testAResetCounterAndADriverThatCameOrWentAddNothing() {
        let rates = Disks.rates(previous: [1: DiskBytes(read: 5000, written: 5000), 2: DiskBytes(read: 9, written: 9)],
                                current: [1: DiskBytes(read: 10, written: 6000), 3: DiskBytes(read: 8000, written: 8000)], seconds: 1)
        XCTAssertEqual(rates.read, 0)
        XCTAssertEqual(rates.written, 1000)
    }

    func testAVolumeThatVanishesLeavesTheRows() {
        var volumes = [Volume(name: "Macintosh HD", free: 50_000_000_000, total: 100_000_000_000),
                       Volume(name: "Stick", free: 1_000_000_000, total: 2_000_000_000)]
        let widget = DiskWidget(gather: { $0(volumes) }, counters: { [:] })
        XCTAssertEqual(widget.sample(context(0))?.rows.filter { $0.label == "Stick" }.count, 1)
        volumes.removeLast()
        XCTAssertEqual(widget.sample(context(60))?.rows.filter { $0.label == "Stick" }.count, 0)
    }

    func testSpaceIsAskedOnceAMinuteAndNotWhileAnAnswerIsOut() {
        var asked = 0, answer: (([Volume]) -> Void)?
        let widget = DiskWidget(gather: { asked += 1; answer = $0 }, counters: { [:] })
        _ = widget.sample(context(0))
        _ = widget.sample(context(120))
        XCTAssertEqual(asked, 1)
        answer?([])
        _ = widget.sample(context(122))
        answer?([])
        _ = widget.sample(context(124))
        XCTAssertEqual(asked, 2)
        _ = widget.sample(context(125, .panelOpened))
        XCTAssertEqual(asked, 3)
    }

    func testCountersAreReadOnlyWhileThePanelIsOpen() {
        var reads: UInt64 = 0
        let widget = DiskWidget(gather: { $0([]) }, counters: { reads += 1; return [1: DiskBytes(read: reads * 2000, written: 0)] })
        func read(_ reading: Reading?) -> String? { reading?.rows.first { $0.label == "Read" }?.value }
        _ = widget.sample(context(0))
        XCTAssertEqual(reads, 0)
        _ = widget.sample(context(1, .panelOpened, open: true))
        XCTAssertEqual(read(widget.sample(context(2, open: true))), "—")
        XCTAssertEqual(read(widget.sample(context(3, open: true))), "2 KB/s")
        _ = widget.sample(context(4))
        XCTAssertEqual(read(widget.sample(context(90, open: true))), "—")
    }

    func testTheBarShowsFreeSpace() {
        let reading = DiskWidget.reading(volumes: [Volume(name: "A", free: 4_000_000_000, total: 100_000_000_000)], rates: nil)
        XCTAssertEqual(reading.lines, [Line("4.0 GB")])
        XCTAssertEqual(reading.severity, .critical)
    }

    func testAFastDiskReadsInGigabytes() {
        XCTAssertEqual(DiskWidget.rate(5_000_000_000), "5.0 GB/s")
        XCTAssertEqual(DiskWidget.rate(12_100_000), "12.1 MB/s")
    }
}
