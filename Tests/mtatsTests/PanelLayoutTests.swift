// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import mtats

final class PanelLayoutTests: XCTestCase {
    private let cores = (1...4).map { Row("Core \($0)", "10%", fraction: 0.1) }

    func test_numberedBars_becomeColumns_fromFourOn() {
        let total = Row("Total", "10%"), group = Row("Performance cores (8)", "10%", fraction: 0.1)
        XCTAssertEqual(PanelLayout.parts([total, group] + cores), [.row(total), .columns(cores), .row(group)])
        XCTAssertEqual(PanelLayout.parts(Array(cores.prefix(3))), cores.prefix(3).map(PanelPart.row))
        let volumes = (1...2).map { Row("Disk \($0)", "1", fraction: 0.5) }
        XCTAssertEqual(PanelLayout.parts(volumes), volumes.map(PanelPart.row))
        let used = Row("", "412 GB used of 994 GB")
        XCTAssertEqual(PanelLayout.parts([volumes[0], used, volumes[1]]), [.row(volumes[0]), .row(used), .row(volumes[1])])
    }

    func test_shortNoteOverRows_isAHeading_andStoppedOnesAreFoldedTogether() {
        let head = Row("", "2 agents"), app = Row("Xcode", "4%")
        XCTAssertEqual(PanelLayout.parts([head, app, Row("", "Busiest apps"), app]),
                       [.row(head), .row(app), .heading("Busiest apps"), .row(app)])
        let note = Row("", "Your own apps only."), wired = Row("Wired", "1 GB")
        XCTAssertEqual(PanelLayout.parts([head, Row("", "Busiest apps"), app, note, wired]),
                       [.row(head), .row(wired), .heading("Busiest apps"), .row(app), .row(note)])
        let live = Row("a", "idle", link: "mtats://agent/1"), gone = Row("b", "stopped · 2d", link: "mtats://agent/2")
        XCTAssertEqual(PanelLayout.parts([head, live, Row("", "Stopped, waiting for an answer"), gone]),
                       [.row(head), .row(live), .stopped([gone])])
        XCTAssertEqual(PanelLayout.links([("agents", [live, gone])], folded: [], showsStopped: false), ["mtats://agent/1"])
        XCTAssertEqual(PanelLayout.links([("agents", [live, gone])], folded: [], showsStopped: true), ["mtats://agent/1", "mtats://agent/2"])
        XCTAssertEqual(PanelLayout.links([("agents", [live])], folded: ["agents"], showsStopped: true), [])
    }

    func test_headingsOverAgents_stayInPlace_andAHeadedListStillGoesLast() {
        let head = Row("", "2 agents"), a = Row("a", "working", link: "mtats://agent/1"), b = Row("b", "idle", link: "mtats://agent/2")
        let week = Row("Claude week", "9%", fraction: 0.09), app = Row("Xcode", "4%")
        XCTAssertEqual(PanelLayout.parts([head, Row("", "Working"), a, Row("", "Idle"), b, week]),
                       [.row(head), .heading("Working"), .row(a), .heading("Idle"), .row(b), .row(week)])
        XCTAssertEqual(PanelLayout.parts([head, Row("", "Idle"), b, Row("", "Busiest apps"), app, Row("", "Your own apps only."), week]),
                       [.row(head), .heading("Idle"), .row(b), .row(week), .heading("Busiest apps"), .row(app), .row(Row("", "Your own apps only."))])
    }

    func test_aFoldedSection_saysThatAnAgentNeedsThePerson_orThatItWarns() {
        let waiting = Row("a", "needs you: input needed", link: "mtats://agent/1")
        XCTAssertEqual(PanelLayout.attention([waiting], severity: .normal), "needs you")
        XCTAssertEqual(PanelLayout.attention([Row("Used", "96%")], severity: .critical), "critical")
        XCTAssertNil(PanelLayout.attention([Row("a", "working", link: "mtats://agent/1")], severity: .normal))
    }

    func test_ids_areUnique_andStayWithTheirRows() {
        let one = Row("app", "1%"), two = Row("app", "2%"), agent = Row("app", "idle", link: "mtats://agent/1")
        func ids(_ rows: [Row]) -> [String] { PanelLayout.identified(PanelLayout.parts(rows), key: PanelLayout.key).map(\.id) }
        XCTAssertEqual(Set(ids([one, two, agent])).count, 3)
        XCTAssertEqual(ids([one, agent]).last, ids([Row("new", "3%"), one, agent]).last)
    }

    func test_theTick_isReadFromTheValue() {
        XCTAssertEqual(PanelLayout.mark("9%, on track 3%"), 0.03)
        for value in ["9%", "on track", "9%, on track x%", "9%, on track 300%"] { XCTAssertNil(PanelLayout.mark(value), value) }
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
