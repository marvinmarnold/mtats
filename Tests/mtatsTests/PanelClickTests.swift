// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

/// The rules behind a click on a status item. Times are seconds on the uptime clock.
final class PanelClickTests: XCTestCase {
    private let cpu = NSObject(), network = NSObject()

    /// Whether `asked` may be shown `after` seconds after `closed` began to close.
    private func mayShow(_ asked: NSObject, closed: NSObject, after: TimeInterval) -> Bool {
        PanelClicks.mayShow(ObjectIdentifier(asked), lastClosed: (ObjectIdentifier(closed), 1000), now: 1000 + after)
    }

    // MARK: - May the panel be shown

    func test_mayShow_aPanelThatNeverClosed() {
        XCTAssertTrue(PanelClicks.mayShow(ObjectIdentifier(cpu), lastClosed: nil, now: 0))
    }

    /// macOS 27: the item's action runs at the press that has just closed the panel.
    func test_mayShow_actionAtThePress_isRefused() {
        XCTAssertFalse(mayShow(cpu, closed: cpu, after: 0.04))
    }

    /// macOS 26: the action runs at the release.
    func test_mayShow_actionAtTheRelease_isRefused() {
        XCTAssertFalse(mayShow(cpu, closed: cpu, after: 0.27))
    }

    func test_mayShow_atTheLimit() {
        XCTAssertTrue(mayShow(cpu, closed: cpu, after: 0.5))
        XCTAssertFalse(mayShow(cpu, closed: cpu, after: 0.49))
    }

    /// The rule's limit: a press held this long shows the panel again.
    func test_mayShow_aLongPress_showsAgain() {
        XCTAssertTrue(mayShow(cpu, closed: cpu, after: 0.6))
    }

    func test_mayShow_aClickAfterAPressElsewhere() {
        XCTAssertTrue(mayShow(cpu, closed: cpu, after: 1))
    }

    /// Network was open and the press on CPU has just closed it.
    func test_mayShow_anotherItemsPanelClosed() {
        XCTAssertTrue(mayShow(cpu, closed: network, after: 0.04))
    }

    /// In the compact layout one item holds every indicator, but each has a panel of its own.
    func test_mayShow_compact_sameIndicatorAndNeighbour() {
        XCTAssertFalse(mayShow(network, closed: network, after: 0.1))
        XCTAssertTrue(mayShow(cpu, closed: network, after: 0.1))
    }

    // MARK: - Is the pointer over the item

    /// The item's window on the main display, with a second display beside it and a third above it.
    private let window = CGRect(x: 621, y: 986, width: 242, height: 24)
    private let main = CGRect(x: 0, y: 0, width: 1616, height: 1010)
    private let beside = CGRect(x: 1616, y: 0, width: 1616, height: 1010)
    private let above = CGRect(x: 0, y: 1010, width: 1616, height: 1010)

    private func isOver(_ x: CGFloat, _ y: CGFloat, display: CGRect?) -> Bool {
        PanelClicks.isOver(window, display: display, pointer: CGPoint(x: x, y: y))
    }

    func test_isOver_onTheItem() {
        XCTAssertTrue(isOver(700, 998, display: main))
    }

    func test_isOver_atTheTopEdgeOfTheScreen() {
        XCTAssertTrue(isOver(700, main.maxY, display: main))
    }

    func test_isOver_besideTheItemOnTheSameDisplay() {
        XCTAssertFalse(isOver(500, 998, display: main))
        XCTAssertFalse(isOver(900, 998, display: main))
    }

    func test_isOver_onAnotherDisplay_atAnotherX() {
        XCTAssertTrue(beside.contains(CGPoint(x: 2316, y: 998)))
        XCTAssertFalse(isOver(2316, 998, display: main))
    }

    func test_isOver_onAnotherDisplay_atTheItemsX() {
        XCTAssertTrue(above.contains(CGPoint(x: 700, y: 2008)))
        XCTAssertFalse(isOver(700, 2008, display: main))
    }

    func test_isOver_aWindowOnNoDisplay() {
        XCTAssertFalse(isOver(700, 998, display: nil))
    }

    // MARK: - What is under the pointer

    /// The compact item as `relayout()` lays it out: the indicators, then the gear.
    private func compact(_ widths: [CGFloat]) -> (slots: [CGRect], gear: CGRect, width: CGFloat) {
        let layout = MenuBarFit.layout(widths: widths)
        let frames = zip(layout.offsets, widths).map { CGRect(x: $0, y: 0, width: $1, height: 24) }
        return (Array(frames.dropLast()), frames[frames.count - 1], layout.total)
    }

    func test_slot_atEachIndicatorsMiddle() {
        let item = compact([46, 48, 62, 47, 11])
        for (index, frame) in item.slots.enumerated() {
            XCTAssertEqual(PanelClicks.slot(at: frame.midX, slots: item.slots, gear: item.gear), .indicator(index))
        }
    }

    func test_slot_inAGap_isTheNearerIndicator() {
        let item = compact([46, 48, 62, 47, 11])
        XCTAssertEqual(PanelClicks.slot(at: item.slots[0].maxX + 1, slots: item.slots, gear: item.gear), .indicator(0))
        XCTAssertEqual(PanelClicks.slot(at: item.slots[1].minX - 1, slots: item.slots, gear: item.gear), .indicator(1))
    }

    func test_slot_onTheGear_isSettings() {
        let item = compact([46, 48, 62, 47, 11])
        for x in [item.gear.minX, item.gear.midX, item.gear.maxX - 0.5] {
            XCTAssertEqual(PanelClicks.slot(at: x, slots: item.slots, gear: item.gear), .settings)
        }
    }

    func test_slot_outsideEverySlot_isTheLastIndicator() {
        let item = compact([46, 48, 62, 47, 11])
        for x in [-5, 0, item.width - 1, item.width + 5] {
            XCTAssertEqual(PanelClicks.slot(at: x, slots: item.slots, gear: item.gear), .indicator(3))
        }
    }

    func test_slot_withNothingAtAll() {
        XCTAssertNil(PanelClicks.slot(at: 10, slots: [], gear: nil))
    }

    /// The two places where the released app opened the middle indicator on macOS 27.
    func test_slot_theLooksTwoPlaces() {
        let item = compact([46, 48, 62, 47, 11])
        XCTAssertEqual(item.width, 230)
        XCTAssertEqual(PanelClicks.slot(at: 16, slots: item.slots, gear: item.gear), .indicator(0))
        XCTAssertEqual(PanelClicks.slot(at: item.width - 7, slots: item.slots, gear: item.gear), .settings)
    }
}
