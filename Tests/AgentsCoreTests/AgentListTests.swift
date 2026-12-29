// SPDX-License-Identifier: MIT
import XCTest
import MTatsPluginKit
@testable import AgentsCore
@testable import mtats_agent

private struct FakeProcesses: ProcessSource {
    var records: [ProcessRecord] = []
    func table() -> [ProcessRecord] { records }
    func usage(_ pid: Int32) -> ProcessUsage? { nil }
    func path(_ pid: Int32) -> String { "" }
    func workingDirectory(_ pid: Int32) -> String? { "/made/up/kite" }
}

/// All names and numbers here are made up.
final class AgentListTests: XCTestCase {
    private let fake = FakeProcesses(records: [1, 2, 3].map { ProcessRecord(pid: $0, ppid: 0, start: 1, uid: 7) }
        + [ProcessRecord(pid: 9, ppid: 0, start: 1, uid: 7, name: "codex")])

    private func make(_ json: String?) -> [AgentEntry] {
        AgentList.make(listed: json.flatMap { ClaudeAgents.parse(Data($0.utf8)) }, table: fake.table(), source: fake,
                       roots: AgentRoots(claudeSessions: URL(fileURLWithPath: "/nowhere")), uid: 7)
    }

    private let listed = """
    [{"sessionId":"a","pid":1,"status":"waiting","waitingFor":"input needed","cwd":"/x/kite","name":"tide"},
     {"sessionId":"bbbbbbbb","id":"bbbb","kind":"background","pid":2,"status":"busy","cwd":"/x/kite","name":"moth"},
     {"sessionId":"c","state":"blocked","cwd":"/x/hill","name":"fern"},{"sessionId":"d","state":"blocked","cwd":"/x/hill"}]
    """

    func testTheStripAndThePanelAgreeOnTheSameInput() {
        let agents = make(listed)
        var settings = BarSettings()
        (settings.lines, settings.colour) = (["agents"], false)
        let strip = Bar.lines(input: BarInput(), agents: agents, here: nil, subtasks: [], settings: settings, width: 400,
                              now: Date(timeIntervalSince1970: 0))[0]
        let rows = AgentsWidget.reading(AgentSummary(agents: agents), weekly: .notSetUp).rows
        XCTAssertEqual(rows[0].value, "3 agents · 1 needs you · +2 stopped")
        XCTAssertTrue(strip.hasPrefix("3 agents · 1 needs you  "), strip)
        XCTAssertTrue(strip.hasSuffix("  +2 stopped"), strip)
        let live = agents.filter(\.live).map(\.name)
        XCTAssertEqual(live, ["tide", "moth", "kite"])
        XCTAssertEqual(rows.dropFirst().prefix(3).map(\.label), live)
        let places = live.compactMap { strip.range(of: $0)?.lowerBound }
        XCTAssertEqual(places.count, 3)
        XCTAssertEqual(places, places.sorted())
    }

    func testStoppedOnesComeLastAndAreCountedApart() {
        let agents = make(listed)
        XCTAssertEqual(agents.suffix(2).map(\.live), [false, false])
        XCTAssertEqual(AgentList.totals(agents), AgentTotals(live: 3, waiting: 1, stopped: 2))
        XCTAssertEqual(agents.first { $0.name == "moth" }?.job, "bbbb")
    }

    func testTwoInOneFolderAreToldApartAndAMissingNameIsTheFolder() {
        let agents = make(#"[{"sessionId":"a","pid":1,"cwd":"/x/kite"},{"sessionId":"b","pid":2,"cwd":"/x/kite","name":""}]"#)
        XCTAssertEqual(Set(agents.map(\.name)), ["kite (1)", "kite (2)", "kite (9)"])
        XCTAssertEqual(Set(agents.map(\.folder)), ["kite"])
        XCTAssertEqual(make(#"[{"sessionId":"a","pid":1,"cwd":"/x/hill","name":"a\u001b[2Jb"}]"#).first { $0.pid == 1 }?.name, "a [2Jb")
    }

    func testAListThatCannotBeHadLeavesWhatTheProcessesSay() {
        let agents = make(nil)
        XCTAssertEqual(agents.map(\.tool), ["codex"])
        XCTAssertEqual(agents.map(\.name), ["kite"])
        XCTAssertEqual(agents.map(\.state), [.running])
    }
}
