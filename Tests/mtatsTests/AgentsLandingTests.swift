// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import AgentsCore
@testable import AgentsWidget
@testable import mtats

/// The agents widget and the store together: what the widget's job finds shows with no tick and no later call.
final class AgentsLandingTests: XCTestCase {
    func test_theJobsResult_changesLabelAndRows_withNoTick() {
        var jobs: [() -> Void] = []
        let found = Reading(lines: [Line("2")], rows: [Row("", "2 agents")])
        let widget = AgentsWidget(gather: { _, _ in found }, start: { jobs.append($0) })
        let fixture = StoreFixture(self)
        let state = fixture.store.add(widget)
        fixture.store.panel(isOpen: true)
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(state.label.lines, [])
        jobs.removeFirst()()
        XCTAssertEqual(state.label.lines, found.lines)
        XCTAssertEqual(state.rows, found.rows)
        XCTAssertEqual(fixture.store.tickCount, 0)
        XCTAssertTrue(jobs.isEmpty)
    }
}
