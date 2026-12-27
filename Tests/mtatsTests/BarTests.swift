// SPDX-License-Identifier: MIT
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
    func test_answer() {
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: nil, now: 1000), .open, "never closed")
        XCTAssertEqual(PanelPress.answer(isOpen: true, closedAt: nil, now: 1000), .close)
        XCTAssertEqual(PanelPress.answer(isOpen: true, closedAt: 1000, now: 1000), .close)
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: 1000, now: 1000.005), .nothing, "this press closed it")
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: 1000, now: 1000.25), .open)
        XCTAssertEqual(PanelPress.answer(isOpen: false, closedAt: 1000, now: 1000.3), .open, "the fading may still run")
    }
}
