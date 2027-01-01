// SPDX-License-Identifier: MIT
import MTatsPluginKit
import Observation
import XCTest
@testable import mtats

/// What the store publishes, seen as a view sees it: through `withObservationTracking`.
final class WidgetStorePublishTests: XCTestCase {
    private let fixtureReading = Reading(lines: [Line(" 50%")], rows: [Row("Total", "50%")], load: 0.5)
    private var fixture: StoreFixture!
    private var widget: CountingWidget!
    private var state: WidgetState!

    override func setUp() {
        fixture = StoreFixture(self)
        widget = CountingWidget()
        widget.next = fixtureReading
        state = fixture.store.add(widget)
    }

    private final class Flag { var notified = false }

    /// A reader of what `read` reads. The flag says whether it was told that something changed.
    private func reader(_ read: @escaping () -> Void) -> Flag {
        let flag = Flag()
        withObservationTracking(read) { flag.notified = true }
        return flag
    }

    private func labelReader(_ state: WidgetState) -> Flag { reader { _ = state.label } }
    private func rowsReader(_ state: WidgetState) -> Flag { reader { _ = state.rows } }

    private func tick(_ reading: Reading?) {
        widget.next = reading
        fixture.store.tick()
    }

    func test_readingDifferingOnlyInRowsOrLoad_doesNotNotifyTheLabel() {
        fixture.store.panel(isOpen: true)
        let label = labelReader(state)
        var other = fixtureReading
        other.rows = [Row("Total", "51%")]
        tick(other)
        other.load = 0.51
        tick(other)
        XCTAssertFalse(label.notified)
        other.severity = .warning
        tick(other)
        XCTAssertTrue(label.notified, "the reader hears a change of the label")
    }

    func test_equalReadingOrNil_notifiesNobody() {
        fixture.store.panel(isOpen: true)
        let label = labelReader(state), rows = rowsReader(state)
        tick(fixtureReading)
        tick(nil)
        XCTAssertFalse(label.notified)
        XCTAssertFalse(rows.notified)
    }

    func test_rowsChange_notifiesNobodyWhileClosed_andOnlyTheRowsWhileOpen() {
        var other = fixtureReading
        other.rows = [Row("Total", "51%")]
        let label = labelReader(state), closed = rowsReader(state)
        tick(other)
        XCTAssertFalse(label.notified)
        XCTAssertFalse(closed.notified)
        fixture.store.panel(isOpen: true)
        let openLabel = labelReader(state), open = rowsReader(state)
        other.rows = [Row("Total", "52%")]
        tick(other)
        XCTAssertFalse(openLabel.notified)
        XCTAssertTrue(open.notified)
        XCTAssertEqual(state.rows, other.rows)
    }

    func test_opening_showsTheRowsHeld_beforeAnyCall() {
        XCTAssertEqual(state.rows, [], "closed: nothing written")
        var seenDuringTheCall: [Row]?
        widget.during = { [unowned self] in seenDuringTheCall = state.rows }
        widget.next = nil
        fixture.store.panel(isOpen: true)
        XCTAssertEqual(seenDuringTheCall, fixtureReading.rows)
        XCTAssertEqual(state.rows, fixtureReading.rows)
    }

    func test_afterClosing_noRowsAreWritten() {
        fixture.store.panel(isOpen: true)
        fixture.store.panel(isOpen: false)
        var other = fixtureReading
        other.rows = [Row("Total", "99%")]
        let rows = rowsReader(state)
        tick(other)
        XCTAssertFalse(rows.notified)
        XCTAssertEqual(state.rows, fixtureReading.rows)
    }

    private func land(_ reading: Reading, from sender: AnyObject) {
        NotificationCenter.default.post(name: Notification.Name("com.mtats.landed"), object: sender, userInfo: ["reading": reading])
    }

    private var landed: Reading { Reading(lines: [Line(" 70%")], rows: [Row("Total", "70%")], load: 0.7) }

    func test_aLandingWithThePanelOpen_changesLabelAndRows_withNoCallAndNoHistory() {
        fixture.store.panel(isOpen: true)
        let calls = widget.calls.count, samples = state.history.samples.count
        land(landed, from: widget)
        XCTAssertEqual(state.label.lines, landed.lines)
        XCTAssertEqual(state.rows, landed.rows)
        XCTAssertEqual(widget.calls.count, calls)
        XCTAssertEqual(state.history.samples.count, samples)
    }

    func test_aLandingWithThePanelClosed_changesOnlyTheLabel() {
        let rows = rowsReader(state)
        land(landed, from: widget)
        XCTAssertEqual(state.label.lines, landed.lines)
        XCTAssertFalse(rows.notified)
    }

    func test_aLandingFromAnUnknownSender_orAWidgetSwitchedOff_changesNothing() {
        let label = labelReader(state)
        land(landed, from: CountingWidget())
        XCTAssertFalse(label.notified)
        fixture.settings.setEnabled(false, widgetID: widget.id)
        fixture.store.settingsChanged()
        land(landed, from: widget)
        XCTAssertEqual(state.held?.reading.lines, fixtureReading.lines)
    }

    func test_oneWidgetsLabel_notifiesNoOtherWidgetsReader() {
        let second = CountingWidget("b")
        second.next = fixtureReading
        let secondState = fixture.store.add(second)
        let first = labelReader(state), others = labelReader(secondState)
        var other = fixtureReading
        other.lines = [Line(" 99%")]
        tick(other)
        XCTAssertTrue(first.notified)
        XCTAssertFalse(others.notified)
    }

    func test_aPanelOfOneWidget_callsAndFillsThatOneOnly() {
        let fixture = StoreFixture(self)
        let (mine, other) = (CountingWidget("mine"), CountingWidget("other"))
        for widget in [mine, other] {
            widget.next = Reading(lines: [Line("1%")], rows: [Row("r", "1")])
            _ = fixture.store.add(widget)
        }
        fixture.store.panel(isOpen: true, only: ["mine"])
        fixture.store.tick()
        XCTAssertEqual(mine.calls.map(\.panelOpen), [false, true, true])
        XCTAssertEqual(other.calls.map(\.panelOpen), [false, false])
        XCTAssertEqual(fixture.store.states.map(\.rows), [[Row("r", "1")], []])
    }
}
