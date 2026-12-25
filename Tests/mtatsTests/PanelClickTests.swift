// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

/// The rule behind a second click on a status item. Times are seconds on the uptime clock.
final class PanelClickTests: XCTestCase {
    private let cpu = NSObject(), network = NSObject()

    /// Whether `asked` may be shown `after` seconds after `closed` began to close.
    private func mayShow(_ asked: NSObject, closed: NSObject, after: TimeInterval) -> Bool {
        PanelClicks.mayShow(ObjectIdentifier(asked), lastClosed: (ObjectIdentifier(closed), 1000), now: 1000 + after)
    }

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
}
