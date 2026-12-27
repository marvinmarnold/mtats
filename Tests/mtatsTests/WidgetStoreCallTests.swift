// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import mtats

/// Who is called, and with what.
final class WidgetStoreCallTests: XCTestCase {
    func test_fastWidget_isCalledOnEveryTick() {
        let fixture = StoreFixture(self), widget = CountingWidget()
        _ = fixture.store.add(widget)
        for _ in 0..<10 { fixture.store.tick() }
        XCTAssertEqual(widget.calls.count, 11)
        XCTAssertTrue(widget.calls.allSatisfy { $0.reason == .tick })
    }

    func test_slowWidget_isCalledOnceInSixtySecondsOfTicks_atOneTwoAndFiveSeconds() {
        for speed in [1.0, 2, 5] {
            let fixture = StoreFixture(self), widget = CountingWidget("s", .slow)
            fixture.settings.refreshInterval = speed
            _ = fixture.store.add(widget)
            let ticks = Int(60 / speed)
            for _ in 0..<(ticks - 1) { fixture.store.tick() }
            XCTAssertEqual(widget.calls.count, 1, "speed \(speed): the call at switch-on alone")
            fixture.store.tick()
            XCTAssertEqual(widget.calls.count, 2, "speed \(speed)")
            for _ in 0..<ticks { fixture.store.tick() }
            XCTAssertEqual(widget.calls.count, 3, "speed \(speed)")
        }
    }

    func test_pushedOrSwitchedOffWidget_isNeverCalledByTheClock() {
        let fixture = StoreFixture(self)
        let pushed = CountingWidget("p", .pushed), off = CountingWidget("off"), on = CountingWidget("on")
        fixture.settings.setEnabled(false, widgetID: "off")
        for widget in [pushed, off, on] { _ = fixture.store.add(widget) }
        for _ in 0..<100 { fixture.store.tick() }
        XCTAssertEqual(pushed.calls.count, 0)
        XCTAssertEqual(off.calls.count, 0)
        XCTAssertEqual(on.calls.count, 101)
    }

    func test_widgetSwitchedOn_isCalledOnceAtOnce() {
        let fixture = StoreFixture(self), fast = CountingWidget("f"), slow = CountingWidget("s", .slow)
        _ = fixture.store.add(fast)
        _ = fixture.store.add(slow)
        XCTAssertEqual([fast.calls.count, slow.calls.count], [1, 1])
        fixture.store.settingsChanged()
        XCTAssertEqual([fast.calls.count, slow.calls.count], [1, 1], "a change of something else calls nobody")
        fixture.settings.setEnabled(false, widgetID: "f")
        fixture.store.settingsChanged()
        fixture.settings.setEnabled(true, widgetID: "f")
        fixture.store.settingsChanged()
        XCTAssertEqual([fast.calls.count, slow.calls.count], [2, 1])
        XCTAssertEqual(fast.calls.last?.reason, .tick)
    }

    /// A reading carries no time: the store notes when it arrived.
    func test_store_notesWhenAReadingArrived() {
        let fixture = StoreFixture(self), widget = CountingWidget()
        widget.next = Reading(lines: [Line("1")])
        let state = fixture.store.add(widget)
        fixture.now = Date(timeIntervalSinceReferenceDate: 7)
        fixture.store.tick()
        XCTAssertEqual(state.held?.arrived, fixture.now)
        widget.next = nil
        fixture.now += 1
        fixture.store.tick()
        XCTAssertEqual(state.held?.arrived, fixture.now - 1, "nil is nothing new")
    }

    func test_openingThePanel_callsEachSwitchedOnWidgetOnce_andClosingCallsNone() {
        let fixture = StoreFixture(self), a = CountingWidget("a"), b = CountingWidget("b", .pushed), off = CountingWidget("off")
        fixture.settings.setEnabled(false, widgetID: "off")
        for widget in [a, b, off] { _ = fixture.store.add(widget) }
        fixture.now = Date(timeIntervalSinceReferenceDate: 100)
        fixture.store.panel(isOpen: true)
        XCTAssertEqual(a.calls.map(\.reason), [.tick, .panelOpened])
        XCTAssertEqual(b.calls.map(\.reason), [.panelOpened])
        XCTAssertEqual(b.calls.first?.now, fixture.now)
        XCTAssertEqual(off.calls.count, 0)
        fixture.store.panel(isOpen: false)
        XCTAssertEqual([a.calls.count, b.calls.count, off.calls.count], [2, 1, 0])
    }
}
