// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

final class MenuBarFitTests: XCTestCase {
    // Notched 1512pt-wide display: the usable status area is right of the notch.
    let rightOfNotch = CGRect(x: 860, y: 950, width: 652, height: 32)

    func test_itemInsideUsableArea_isNotHidden() {
        let item = CGRect(x: 1200, y: 950, width: 60, height: 24)
        XCTAssertFalse(MenuBarFit.isHidden(itemFrame: item, hasScreen: true, usable: rightOfNotch))
    }

    func test_itemUnderTheNotch_isHidden() {
        let item = CGRect(x: 780, y: 950, width: 60, height: 24)
        XCTAssertTrue(MenuBarFit.isHidden(itemFrame: item, hasScreen: true, usable: rightOfNotch))
    }

    func test_itemPartlyCutOffByTheNotch_isHidden() {
        let item = CGRect(x: 840, y: 950, width: 60, height: 24)
        XCTAssertTrue(MenuBarFit.isHidden(itemFrame: item, hasScreen: true, usable: rightOfNotch))
    }

    func test_itemParkedOffscreen_isHidden() {
        let item = CGRect(x: -4000, y: 950, width: 60, height: 24)
        XCTAssertTrue(MenuBarFit.isHidden(itemFrame: item, hasScreen: true, usable: rightOfNotch))
    }

    func test_itemWithNoWindowOrScreen_isHidden() {
        XCTAssertTrue(MenuBarFit.isHidden(itemFrame: nil, hasScreen: true, usable: rightOfNotch))
        XCTAssertTrue(MenuBarFit.isHidden(itemFrame: CGRect(x: 1200, y: 950, width: 60, height: 24), hasScreen: false, usable: rightOfNotch))
    }

    // A single odd reading (screen waking, space switch) must not permanently collapse the bar.
    func test_debounce_resetsOnAVisibleReading() {
        var debounce = HiddenDebounce()
        XCTAssertFalse(debounce.record(hidden: true))
        XCTAssertFalse(debounce.record(hidden: true))
        XCTAssertFalse(debounce.record(hidden: false))
        XCTAssertFalse(debounce.record(hidden: true))
        XCTAssertFalse(debounce.record(hidden: true))
        XCTAssertTrue(debounce.record(hidden: true))
    }

    func test_layout_placesSlotsLeftToRightWithGapsAndPadding() {
        let layout = MenuBarFit.layout(widths: [40, 50, 30])
        let expectedOffsets: [CGFloat] = [2, 45, 98]
        XCTAssertEqual(layout.offsets, expectedOffsets)
        XCTAssertEqual(layout.total, CGFloat(130))
    }

    func test_layout_ofNothing_isEmpty() {
        let layout = MenuBarFit.layout(widths: [])
        XCTAssertTrue(layout.offsets.isEmpty)
        XCTAssertEqual(layout.total, 0)
    }

    func test_combinedWidth_isNarrowerThanSeparateItems() {
        let widths: [CGFloat] = [40, 50, 30]
        let separate: CGFloat = widths.reduce(0) { $0 + $1 + MenuBarFit.itemPadding }
        let combined: CGFloat = MenuBarFit.layout(widths: widths).total
        XCTAssertLessThan(combined, separate, "combining must take less room than separate items")
    }
}

final class AutoCollapsePolicyTests: XCTestCase {
    // With a monitor attached it may be the main display; collapsing would squeeze it for the sake
    // of a laptop screen that is barely looked at.
    func test_allowed_onlyWhenEveryDisplayIsBuiltIn() {
        XCTAssertTrue(MenuBarFit.autoCollapseAllowed(displayIsBuiltIn: [true]))
        XCTAssertFalse(MenuBarFit.autoCollapseAllowed(displayIsBuiltIn: [true, false]))
        XCTAssertFalse(MenuBarFit.autoCollapseAllowed(displayIsBuiltIn: [false]))
        XCTAssertFalse(MenuBarFit.autoCollapseAllowed(displayIsBuiltIn: [false, false]))
    }

    func test_allowed_whenThereAreNoDisplaysToJudge_isFalse() {
        XCTAssertFalse(MenuBarFit.autoCollapseAllowed(displayIsBuiltIn: []))
    }
}

final class SettingsPlacementTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 78, width: 1452, height: 688) // below the menu bar, bottom-origin

    func testHangsJustBelowTheAnchorCenteredOnIt() {
        let anchor = CGRect(x: 700, y: 766, width: 24, height: 30) // status item window, top of screen
        let origin = SettingsPlacement.origin(size: CGSize(width: 360, height: 280), below: anchor, in: visible)
        XCTAssertEqual(origin.x, 700 + 12 - 180)
        XCTAssertEqual(origin.y, 766 - 4 - 280) // 4pt gap under the menu bar, not screen-centered
    }

    func testClampsToTheRightEdgeWhenAnchorIsNearIt() {
        let anchor = CGRect(x: 1430, y: 766, width: 24, height: 30)
        let origin = SettingsPlacement.origin(size: CGSize(width: 360, height: 280), below: anchor, in: visible)
        XCTAssertEqual(origin.x, 1452 - 360)
    }
}
