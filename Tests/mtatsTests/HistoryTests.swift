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
        let positions = GraphAxis.x(GraphAxis.pieces((0..<10).map(at)), width: 100, columns: 11)
        XCTAssertEqual(positions, (1...10).map { CGFloat($0 * 10) })
        XCTAssertEqual(GraphAxis.y(0, height: 36), 36)
        XCTAssertEqual(GraphAxis.y(1, height: 36), 0)
        XCTAssertEqual(GraphAxis.y(1.5, height: 36), 0)
        XCTAssertEqual(GraphAxis.index(at: 100, in: positions), 9)
        XCTAssertEqual(GraphAxis.index(at: 89, in: positions), 8)
        XCTAssertEqual(GraphAxis.index(at: -50, in: positions), 0)
        XCTAssertNil(GraphAxis.index(at: 5, in: []))
    }

    func test_aSleep_breaksTheGraph_andIsNotCountedAsMeasured() {
        let awake = [0, 2, 4, 6].map(at), slept = awake + [30_000, 30_002].map(at)
        XCTAssertEqual(GraphAxis.pieces(awake), [0..<4])
        XCTAssertEqual(GraphAxis.pieces(slept), [0..<4, 4..<6])
        XCTAssertEqual(GraphAxis.pieces([0, 2, 4, 9, 14].map(at)), [0..<5], "Low Power Mode is no gap")
        XCTAssertEqual(GraphAxis.span(awake, GraphAxis.pieces(awake)), "Last 6 s")
        XCTAssertEqual(GraphAxis.span(slept, GraphAxis.pieces(slept)), "8 s, with gaps")
        let positions = GraphAxis.x(GraphAxis.pieces(slept), width: 299)
        XCTAssertEqual(positions[4] - positions[3], CGFloat(GraphAxis.gapColumns + 1), accuracy: 0.001)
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
