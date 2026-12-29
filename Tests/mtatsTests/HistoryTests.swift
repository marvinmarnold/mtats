// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import mtats

final class HistoryTests: XCTestCase {
    private func at(_ second: Int) -> Date { Date(timeIntervalSinceReferenceDate: Double(second)) }

    func test_ringBuffer_keepsTheNewestInOrder_andHoldsValuesToTheScale() {
        var history = History()
        XCTAssertTrue(history.samples.isEmpty)
        history.append(-1, at: at(0))
        history.append(2, at: at(1))
        XCTAssertEqual(history.samples.map(\.value), [0, 1])
        for second in 2..<(History.capacity + 5) { history.append(0.5, at: at(second)) }
        XCTAssertEqual(history.samples.count, History.capacity)
        XCTAssertEqual(history.samples.map(\.time), (5..<(History.capacity + 5)).map(at))
    }

    func test_axis_newestAtTheRightEdge_oneColumnForEachSample() {
        XCTAssertEqual(GraphAxis.x(9, of: 10, width: 100, columns: 11), 100)
        XCTAssertEqual(GraphAxis.x(8, of: 10, width: 100, columns: 11), 90)
        XCTAssertEqual(GraphAxis.y(0, height: 36), 36)
        XCTAssertEqual(GraphAxis.y(1, height: 36), 0)
        XCTAssertEqual(GraphAxis.y(1.5, height: 36), 0)
        XCTAssertEqual(GraphAxis.index(at: 100, of: 10, width: 100, columns: 11), 9)
        XCTAssertEqual(GraphAxis.index(at: 89, of: 10, width: 100, columns: 11), 8)
        XCTAssertEqual(GraphAxis.index(at: -50, of: 10, width: 100, columns: 11), 0)
        XCTAssertNil(GraphAxis.index(at: 5, of: 0, width: 100))
        XCTAssertEqual(GraphAxis.span(40), "Last 40 s")
        XCTAssertEqual(GraphAxis.span(598), "Last 10 min")
    }

    func test_store_appendsOnATickOnly_andHandsTheGraphToAnOpenPanelOnly() {
        let fixture = StoreFixture(self), widget = CountingWidget()
        widget.next = Reading(lines: [Line("1")], load: 0.25)
        let state = fixture.store.add(widget)
        fixture.store.tick()
        XCTAssertEqual(state.history.samples.map(\.value), [0.25, 0.25])
        XCTAssertTrue(state.graph.isEmpty)
        fixture.store.panel(isOpen: true)
        XCTAssertEqual(state.graph.count, 2)
        fixture.store.tick()
        XCTAssertEqual(state.graph.count, 3)
        fixture.store.panel(isOpen: false)
        XCTAssertTrue(state.graph.isEmpty)
    }
}
