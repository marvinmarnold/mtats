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

    // Labels begin at 2, 45 and 88, with 3 between neighbours.
    func test_indexAtAPress_isTheLabelUnderIt() {
        let lefts: [CGFloat] = [2, 45, 88]
        for (x, index) in [(2, 0), (20, 0), (46, 1), (60, 1), (100, 2), (43, 0), (44, 1), (-5, 0), (500, 2)] as [(CGFloat, Int)] {
            XCTAssertEqual(BarLayout.index(at: x, lefts: lefts), index, "\(x)")
        }
        for x: CGFloat in [-5, 2, 500] { XCTAssertEqual(BarLayout.index(at: x, lefts: [2]), 0) }
    }

    func test_theWaitingMark_endsInsideTheLabel() {
        let waiting = WidgetLabel(icon: "terminal", lines: [Line("● 1  3")], severity: .warning)
        XCTAssertTrue(waiting.markEnd.map { $0 > 0 && $0 < waiting.size.width } ?? false)
        XCTAssertNil(WidgetLabel(icon: "terminal", lines: [Line("3")], severity: .normal).markEnd)
    }

    func test_checkup_hasAnItemOnlyWhenNothingElseHasOne() {
        for (ids, kept) in [(["cpu", "checkup", "ram"], ["cpu", "ram"]), (["checkup"], ["checkup"]), (["cpu"], ["cpu"])] {
            XCTAssertEqual(BarLayout.groups(ids, compact: false).map(\.ids), kept.map { [$0] }, "\(ids)")
            XCTAssertEqual(BarLayout.groups(ids, compact: true).map(\.ids), [kept], "\(ids)")
        }
    }

    func test_checkup_opensBelowCPU_orBelowTheFirstWidget() {
        let all = ["agents", "checkup", "cpu", "ram"]
        for (pressed, shown, opened) in [(["cpu"], all, ["cpu", "checkup"]), (["agents"], all, ["agents"]), (["agents", "cpu", "ram"], all, ["agents", "cpu", "ram", "checkup"]),
                                         (["ram"], ["checkup", "ram"], ["ram", "checkup"]), (["cpu"], ["cpu", "ram"], ["cpu"]), (["checkup"], ["checkup"], ["checkup"])] {
            XCTAssertEqual(BarLayout.opened(pressed, shown: shown), opened, "\(pressed) of \(shown)")
        }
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
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: nil, now: 1000), .open, "never closed")
        XCTAssertEqual(PanelPress.answer(isOpen: true, closedAt: nil, now: 1000), .close)
        XCTAssertEqual(PanelPress.answer(isOpen: true, closedAt: 1000, now: 1000), .close)
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: 1000, now: 1000.005), .nothing, "this press closed it")
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: 1000, now: 1000.25), .open)
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: 1000, now: 1000.3), .open, "the fading may still run")
    }

    func test_answer_toAPressOnAnotherItem() {
        XCTAssertEqual(PanelPress.answer(isOpen: true, closedAt: nil, now: 1000, otherItem: true), .open, "it moves the panel")
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: 1000, now: 1000.005, otherItem: true), .open, "also when this press closed it")
    }

    func test_answer_toAPressOnALabel() {
        func answer(_ pressed: String?, isOpen: Bool) -> PanelPress {
            PanelPress.answer(isOpen: isOpen, closedAt: 1000, now: 1000.005, pressed: pressed, openedAt: "cpu")
        }
        XCTAssertEqual(answer("ram", isOpen: true), .open, "another label moves it")
        XCTAssertEqual(answer("ram", isOpen: false), .open, "also when this press closed it")
        XCTAssertEqual(answer("cpu", isOpen: true), .close)
        XCTAssertEqual(answer("cpu", isOpen: false), .nothing)
        XCTAssertEqual(answer(nil, isOpen: true), .close, "a key, VoiceOver or an item of its own")
        XCTAssertEqual(answer(nil, isOpen: false), .nothing)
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

final class BarSpokenTests: XCTestCase {
    func test_spokenValue_saysTheArrows_attention_andTheExtraWords() {
        let label = WidgetLabel(icon: "network", lines: [Line(" 1 KB/s ", icon: "mtats.down"), Line("2 KB/s", icon: "mtats.up"), Line("third")],
                                severity: .warning, spoken: "week 40%")
        XCTAssertEqual(label.spokenValue, "download 1 KB/s, upload 2 KB/s, needs attention, week 40%")
    }

    /// A real item: what VoiceOver reads follows the label.
    func test_item_readsOutEachWidget_andFollowsItsLabel() throws {
        _ = NSApplication.shared
        let fixture = StoreFixture(self), widget = CountingWidget("spoken")
        widget.next = Reading(lines: [Line("1%")])
        let state = fixture.store.add(widget)
        let item = BarItem(name: "mtats.test.spoken", widgets: [state], panel: Panel(content: { fatalError() }, onChange: { _ in }))
        defer { NSStatusBar.system.removeStatusItem(item.item) }
        let element = try XCTUnwrap(item.accessibilityChildren()?.first as? NSAccessibilityElement)
        XCTAssertEqual(element.accessibilityLabel(), state.widget.displayName)
        XCTAssertEqual(element.accessibilityValue() as? String, "1%")
        widget.next = Reading(lines: [Line("2%")])
        fixture.store.tick()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(element.accessibilityValue() as? String, "2%")
    }
}
