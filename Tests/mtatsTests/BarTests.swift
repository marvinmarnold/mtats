// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import XCTest
@testable import mtats

final class BarLayoutTests: XCTestCase {
    func test_noChoice_isCompactForOneDisplayWithANotchAlone() {
        XCTAssertTrue(BarLayout.isCompact(asked: nil, notches: [true]))
        for notches in [[false], [true, false], []] {
            XCTAssertFalse(BarLayout.isCompact(asked: nil, notches: notches), "\(notches)")
        }
    }

    func test_eachChoice_winsOverEveryDisplay() {
        for notches in [[true], [false], [true, false], []] {
            XCTAssertTrue(BarLayout.isCompact(asked: true, notches: notches))
            XCTAssertFalse(BarLayout.isCompact(asked: false, notches: notches))
        }
    }

    // The names are literal: a changed name loses everybody's saved place.
    func test_groups_nameTheItems_inTheListsOrder() {
        XCTAssertEqual(BarLayout.groups(["cpu", "ram"], compact: true).map(\.name), ["mtats.compact"])
        XCTAssertEqual(BarLayout.groups(["cpu", "ram"], compact: true).map(\.ids), [["cpu", "ram"]])
        XCTAssertEqual(BarLayout.groups(["cpu", "ram"], compact: false).map(\.name), ["mtats.widget.cpu", "mtats.widget.ram"])
        XCTAssertEqual(BarLayout.groups(["cpu", "ram"], compact: false).map(\.ids), [["cpu"], ["ram"]])
    }

    func test_groups_ofNoWidgets_areNone() {
        for compact in [false, true] { XCTAssertTrue(BarLayout.groups([], compact: compact).isEmpty) }
    }
}

/// Times are seconds on the uptime clock.
final class PanelPressTests: XCTestCase {
    // macOS can report a click on the panel itself as one elsewhere: that one must not close it, every other one must.
    func test_onlyAClickThatNamesThePanelsWindow_isItsOwn() {
        let panel = NSWindow(), other = NSWindow()
        XCTAssertTrue(Panel.isOwn(panel, panel: panel))
        XCTAssertFalse(Panel.isOwn(nil, panel: panel), "another app's window, also one over the panel")
        XCTAssertFalse(Panel.isOwn(other, panel: panel), "another window of ours")
        XCTAssertFalse(Panel.isOwn(nil, panel: nil), "no panel")
    }

    func test_answer() {
        XCTAssertEqual(PanelPress.answer(isOpen: false, sameItem: true, closedAt: nil, now: 1000), .open, "never closed")
        XCTAssertEqual(PanelPress.answer(isOpen: true, sameItem: true, closedAt: nil, now: 1000), .close)
        XCTAssertEqual(PanelPress.answer(isOpen: true, sameItem: true, closedAt: 1000, now: 1000), .close)
        XCTAssertEqual(PanelPress.answer(isOpen: false, sameItem: true, closedAt: 1000, now: 1000.005), .nothing, "this press closed it")
        XCTAssertEqual(PanelPress.answer(isOpen: false, sameItem: true, closedAt: 1000, now: 1000.25), .open)
        XCTAssertEqual(PanelPress.answer(isOpen: false, sameItem: true, closedAt: 1000, now: 1000.3), .open, "the fading may still run")
        XCTAssertEqual(PanelPress.answer(isOpen: true, sameItem: false, closedAt: nil, now: 1000), .open, "another item switches")
        XCTAssertEqual(PanelPress.answer(isOpen: false, sameItem: false, closedAt: 1000, now: 1000.005), .open, "its press closed the other's")
    }
}

/// A real item, whose label grows and then shrinks.
final class GrowOnlyTests: XCTestCase {
    private func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }

    func test_aLabelThatGoesFromALongTextToAShortOne_keepsItsWidth() {
        _ = NSApplication.shared
        let fixture = StoreFixture(self), widget = CountingWidget("grow")
        widget.next = Reading(lines: [Line("1")])
        let state = fixture.store.add(widget)
        let panel = Panel(content: { fatalError() }, onChange: { _ in })
        let item = BarItem(name: "mtats.test.grow", widgets: [state], panel: panel)
        defer { NSStatusBar.system.removeStatusItem(item.item) }
        wait()
        let short = item.item.length
        widget.next = Reading(lines: [Line("888888888888")])
        fixture.store.tick()
        wait()
        let long = item.item.length
        XCTAssertGreaterThan(long, short + 20, "the item did not grow with its label")
        XCTAssertEqual(item.frame.width, long)
        widget.next = Reading(lines: [Line("1")])
        fixture.store.tick()
        wait()
        XCTAssertEqual(item.item.length, long)
    }
}
