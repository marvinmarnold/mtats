// SPDX-License-Identifier: MIT
import XCTest
import MTatsPluginKit
@testable import AgentsCore
@testable import AgentsWidget
@testable import mtats_agent

private struct FakeProcesses: ProcessSource {
    var records: [ProcessRecord] = []
    var scripts: [Int32: String] = [:]
    func script(_ pid: Int32) -> String? { scripts[pid] }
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

    func testEveryToolIsNamedAndTheBackgroundServerIsNoAgent() {
        let dsh = "/made/up/dsh-1/node_modules/@deepseek-ai/dsh/lib/bin.js"
        let records = [ProcessRecord(pid: 2, ppid: 1, start: 1, uid: 7), ProcessRecord(pid: 10, ppid: 2, start: 5, uid: 7),
                       ProcessRecord(pid: 11, ppid: 10, start: 6, uid: 7, name: "node"),
                       ProcessRecord(pid: 12, ppid: 10, start: 6, uid: 7, name: "node"),
                       ProcessRecord(pid: 13, ppid: 10, start: 6, uid: 7, name: "agy"),
                       ProcessRecord(pid: 14, ppid: 1, start: 6, uid: 7, name: "agy")]
        let agents = AgentList.make(listed: [ListedAgent(pid: 10, sessionId: "a", name: "tide")], table: records,
                                    source: FakeProcesses(records: records, scripts: [11: dsh, 12: "/made/up/server.js"]),
                                    roots: AgentRoots(claudeSessions: URL(fileURLWithPath: "/nowhere")), uid: 7)
        XCTAssertEqual(Set(agents.map(\.toolName)), ["Claude Code", "GLM", "Antigravity"])
        XCTAssertEqual(agents.count, 3)
        XCTAssertEqual(agents.first { $0.tool == "glm" }?.id, "11-6")
        XCTAssertEqual(agents.first { $0.tool == "glm" }?.startedBy, "tide")
        let head = AgentsWidget.reading(AgentSummary(agents: agents), weekly: .notSetUp).rows[0].value
        XCTAssertEqual(head, "3 agents (1 Antigravity, 1 Claude Code, 1 GLM) · 1 idle")
    }

    func testOtherAgentsAreFoundByNameAndOrdinaryProgramsAreNot() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(" mine \r\na-very-long-agent-name\n\nclaude\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let native = [20: "aider", 21: "opencode", 22: "mine", 23: "a-very-long-agen", 24: "vim", 25: "less",
                      26: "htop", 27: "ssh", 28: "claude", 29: "zsh"]
        let scripted: [Int32: (String, String)] = [
            30: ("node", "/made/up/bin/gemini"), 31: ("node", "/x/node_modules/@qwen-code/qwen-code/cli.js"),
            32: ("Python", "/made/up/bin/aider"), 33: ("python3.12", "goose"), 34: ("node", "/x/cursor-agent/versions/1/index.js"),
            35: ("node", "/made/up/amp.js"), 36: ("python3", "/made/up/gemini/server.py")]
        // Pid 40 was left by its parent, so a server; 41 is a second process of one session.
        var records = native.map { ProcessRecord(pid: Int32($0.key), ppid: 2, start: 1, uid: 7, name: $0.value) }
        records += scripted.map { ProcessRecord(pid: $0.key, ppid: 2, start: 1, uid: 7, name: $0.value.0) }
        records += [ProcessRecord(pid: 40, ppid: 1, start: 1, uid: 7, name: "opencode"),
                    ProcessRecord(pid: 41, ppid: 21, start: 2, uid: 7, name: "opencode")]
        let roots = AgentRoots(claudeSessions: URL(fileURLWithPath: "/nowhere"), ownNames: file)
        let found = roots.sessions(records, claudePIDs: [], uid: 7,
                                   source: FakeProcesses(records: records, scripts: scripted.mapValues(\.1)))
        XCTAssertEqual(found, [20: "aider", 21: "opencode", 22: "mine", 23: "a-very-long-agent-name", 30: "gemini",
                               31: "qwen", 32: "aider", 33: "goose", 34: "cursor-agent"])
    }

    func testAStoppedOneShowsWhatItNeedsAndDoesNotNeedYouNow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("ab12"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"needs":"approve the\nplan","updatedAt":"1970-01-02T00:00:00.000Z","other":1}"#.utf8)
            .write(to: folder.appendingPathComponent("ab12/state.json"))
        let note = JobNote.read(job: "ab12", folder: folder)
        XCTAssertEqual(note, JobNote(needs: "approve the plan", updated: Date(timeIntervalSince1970: 86400)))
        XCTAssertNil(JobNote.read(job: "gone", folder: folder))
        let gone = AgentEntry(id: "g", name: "fern", state: .idle, live: false)
        let reading = AgentsWidget.reading(AgentSummary(agents: [gone]), weekly: .notSetUp, notes: ["g": note!],
                                           now: Date(timeIntervalSince1970: 86400 * 4))
        XCTAssertEqual(reading.severity, .normal)
        XCTAssertEqual(reading.rows[2], Row("fern", "stopped · Claude Code · 3d · approve the plan"))
    }

    func testTheStripAndThePanelAgreeOnTheSameInput() {
        let agents = make(listed)
        var settings = BarSettings()
        (settings.lines, settings.colour) = (["agents"], false)
        let strip = Bar.lines(input: BarInput(), agents: agents, here: nil, subtasks: [], settings: settings, width: 400,
                              now: Date(timeIntervalSince1970: 0))[0]
        let rows = AgentsWidget.reading(AgentSummary(agents: agents), weekly: .notSetUp).rows
        XCTAssertEqual(rows[0].value, "3 agents (2 Claude Code, 1 Codex) · 1 needs you · +2 stopped")
        XCTAssertTrue(strip.hasPrefix("2 Claude Code, 1 Codex · 1 needs you  "), strip)
        XCTAssertTrue(strip.hasSuffix("  +2 stopped"), strip)
        let live = agents.filter(\.live).map(\.name)
        XCTAssertEqual(live, ["tide", "moth", "kite"])
        XCTAssertEqual(rows.filter { !$0.label.isEmpty }.prefix(3).map(\.label), live)
        let places = live.compactMap { strip.range(of: $0)?.lowerBound }
        XCTAssertEqual(places.count, 3)
        XCTAssertEqual(places, places.sorted())
    }

    func testStatusDecidesForALiveSessionAndStateOnlyWithoutOne() {
        func state(_ fields: String) -> AgentState? { ClaudeAgents.parse(Data("[{\(fields)}]".utf8))?.first?.agentState }
        XCTAssertEqual(state(#""pid":1,"status":"idle","state":"working""#), .idle)
        XCTAssertEqual(state(#""pid":1,"status":"busy","state":"working""#), .working)
        XCTAssertEqual(state(#""pid":1,"status":"busy""#), .working)
        XCTAssertEqual(state(#""pid":1,"status":"waiting","waitingFor":"input needed""#), .needsYou)
        XCTAssertEqual(state(#""state":"blocked""#), .needsYou)
        XCTAssertEqual(state(#""pid":1,"state":"working""#), .working)
        XCTAssertEqual(state(#""status":"idle","state":"blocked""#), .needsYou)
        let agents = make(#"[{"sessionId":"a","pid":1,"status":"idle","state":"working","name":"moth"}]"#)
        XCTAssertEqual(agents.first { $0.name == "moth" }?.words, "idle")
        XCTAssertEqual(AgentList.idleWords(agents), "1 idle")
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

    func testWhatIsOverIsNotListedAndWhatWaitsIs() {
        let records = [ProcessRecord(pid: 2, ppid: 1, start: 1, uid: 7, name: "tmux"),
                       ProcessRecord(pid: 10, ppid: 2, start: 2, uid: 7, name: "claude"),
                       ProcessRecord(pid: 11, ppid: 0, start: 3, uid: 7, name: "claude")]
        let listed = [ListedAgent(sessionId: "gone", state: "working", kind: "background"),
                      ListedAgent(sessionId: "fresh", state: "blocked", id: "new", kind: "background"),
                      ListedAgent(sessionId: "stale", state: "blocked", id: "old", kind: "background"),
                      ListedAgent(pid: 10, sessionId: "tmux", status: "idle"),
                      ListedAgent(pid: 11, sessionId: "done", status: "idle", kind: "background")]
        let now = Date(timeIntervalSince1970: 10 * 86400)
        func ids(_ table: [ProcessRecord]) -> Set<String> {
            Set(AgentList.make(listed: listed, table: table, source: FakeProcesses(records: table),
                               roots: AgentRoots(claudeSessions: URL(fileURLWithPath: "/nowhere")), uid: 7, now: now,
                               noted: { $0 == "old" ? Date(timeIntervalSince1970: 0) : now }).map(\.id))
        }
        XCTAssertEqual(ids(records), ["fresh"])
        // With a client attached, the tmux session has a tab to go to.
        XCTAssertEqual(ids(records + [ProcessRecord(pid: 12, ppid: 5, start: 4, uid: 7, name: "tmux")]), ["fresh", "tmux"])
    }
}
