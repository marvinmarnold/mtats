// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import mtats

final class PanelLayoutTests: XCTestCase {
    private let cores = (1...4).map { Row("Core \($0)", "10%", fraction: 0.1) }

    func test_numberedBars_becomeColumns_fromFourOn() {
        let total = Row("Total", "10%"), group = Row("Performance cores (8)", "10%", fraction: 0.1)
        XCTAssertEqual(PanelLayout.parts([total] + cores + [group]), [.row(total), .columns(cores), .row(group)])
        XCTAssertEqual(PanelLayout.parts(Array(cores.prefix(3))), cores.prefix(3).map(PanelPart.row))
        let volumes = (1...2).map { Row("Disk \($0)", "1", fraction: 0.5) }
        XCTAssertEqual(PanelLayout.parts(volumes + cores), volumes.map(PanelPart.row) + [.columns(cores)])
    }

    func test_shortNoteOverRows_isAHeading_andStoppedOnesAreFoldedTogether() {
        let head = Row("", "2 agents"), app = Row("Xcode", "4%")
        XCTAssertEqual(PanelLayout.parts([head, app, Row("", "Busiest apps"), app]),
                       [.row(head), .row(app), .heading("Busiest apps"), .row(app)])
        let live = Row("a", "idle", link: "mtats://agent/1"), gone = Row("b", "stopped · 2d", link: "mtats://agent/2")
        XCTAssertEqual(PanelLayout.parts([head, live, Row("", "Stopped, waiting for an answer"), gone]),
                       [.row(head), .row(live), .stopped([gone])])
        XCTAssertEqual(PanelLayout.links([("agents", [live, gone])], folded: [], showsStopped: false), ["mtats://agent/1"])
        XCTAssertEqual(PanelLayout.links([("agents", [live, gone])], folded: [], showsStopped: true), ["mtats://agent/1", "mtats://agent/2"])
        XCTAssertEqual(PanelLayout.links([("agents", [live])], folded: ["agents"], showsStopped: true), [])
    }

    func test_opening_isAtTheItemsOwnWidget_orAtTheFirstForTheOneItem() {
        XCTAssertEqual(PanelLayout.opening(item: ["ram"], all: ["cpu", "ram"]).at, "ram")
        XCTAssertEqual(PanelLayout.opening(item: ["ram"], all: ["cpu", "ram"]).unfold, "ram")
        XCTAssertEqual(PanelLayout.opening(item: ["cpu", "ram"], all: ["cpu", "ram"]).at, "cpu")
        XCTAssertNil(PanelLayout.opening(item: ["cpu", "ram"], all: ["cpu", "ram"]).unfold)
    }

    func test_folding_isRemembered() {
        let defaults = temporaryDefaults(), settings = SettingsStore(defaults: defaults), selection = PanelSelection()
        selection.save = { settings.foldedSections = $0 }
        selection.toggle("cpu")
        selection.toggle("ram")
        selection.toggle("cpu")
        XCTAssertEqual(SettingsStore(defaults: defaults).foldedSections, ["ram"])
    }
}
