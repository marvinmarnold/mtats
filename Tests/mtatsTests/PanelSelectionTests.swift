// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

final class PanelSelectionTests: XCTestCase {
    func test_step_startsAtAnEnd_movesByOne_andStopsAtTheEnds() {
        let links = ["a", "b", "c"]
        XCTAssertEqual(PanelSelection.step(links, from: nil, by: 1), "a")
        XCTAssertEqual(PanelSelection.step(links, from: nil, by: -1), "c")
        XCTAssertEqual(PanelSelection.step(links, from: "a", by: 1), "b")
        XCTAssertEqual(PanelSelection.step(links, from: "c", by: 1), "c")
        XCTAssertEqual(PanelSelection.step(links, from: "a", by: -1), "a")
        XCTAssertEqual(PanelSelection.step(links, from: "gone", by: 1), "a")
        XCTAssertNil(PanelSelection.step([], from: nil, by: 1))
    }
}
