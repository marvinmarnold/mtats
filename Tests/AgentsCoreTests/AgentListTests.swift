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
        XCTAssertEqual(head, "3 agents (1 Antigravity, 1 Claude Code, 1 GLM) · 3 quiet")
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
        XCTAssertEqual(rows[0].value, "3 agents (2 Claude Code, 1 Codex) · 1 needs you · 1 quiet · +2 stopped")
        XCTAssertTrue(strip.hasPrefix("Other sessions: 3 (2 Claude Code, 1 Codex) · 1 needs you: "), strip)
        XCTAssertTrue(strip.hasSuffix(" · 2 stopped jobs"), strip)
        let live = agents.filter(\.live).map(\.name)
        XCTAssertEqual(live, ["tide", "moth", "kite"])
        XCTAssertEqual(rows.dropFirst().filter { !$0.label.isEmpty }.prefix(3).map(\.label), live)
        let places = live.compactMap { strip.range(of: $0)?.lowerBound }
        XCTAssertEqual(places.count, 2)  // the quiet one is only counted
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
        XCTAssertEqual(agents.first { $0.name == "moth" }?.words, "replied")
        XCTAssertEqual(AgentList.quietWords(agents), "2 quiet")  // and the codex process
    }

    /// Made-up sessions, one of each group, with this Mac's time at 1,000,000 s. The mod draws the same cache.
    private func scene() throws -> [AgentEntry] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"sessionId":"fern","status":"idle","statusUpdatedAt":999280000}"#.utf8).write(to: folder.appendingPathComponent("3.json"))
        let records = [1, 2, 3, 4].map { ProcessRecord(pid: $0, ppid: 0, start: 1, uid: 7) }
            + [ProcessRecord(pid: 9, ppid: 0, start: 1, uid: 7, name: "codex")]
        let json = """
        [{"sessionId":"me","pid":1,"status":"busy","cwd":"/x/ash","name":"ash","startedAt":999940000},
         {"sessionId":"tide","pid":2,"status":"waiting","waitingFor":"input needed","cwd":"/x/kite","name":"tide","startedAt":999640000},
         {"sessionId":"fern","pid":3,"status":"idle","cwd":"/x/hill","name":"fern","startedAt":989200000},
         {"sessionId":"moth","pid":4,"status":"idle","cwd":"/x/kite","name":"moth","startedAt":996400000},
         {"sessionId":"gone","state":"blocked","cwd":"/x/hill","name":"old"}]
        """
        var agents = AgentList.make(listed: ClaudeAgents.parse(Data(json.utf8)), table: records, source: FakeProcesses(records: records),
                                    roots: AgentRoots(claudeSessions: folder), uid: 7, subtasks: { $0 == "moth" ? 2 : 0 })
        // The process start is not part of the scene.
        for i in agents.indices where agents[i].tool == "codex" { agents[i].started = 999_460 }
        return agents
    }

    func testBothListsHaveTheSameGroupsOrderAndWords() throws {
        let agents = try scene()
        XCTAssertEqual(agents.map(\.name), ["tide", "ash", "moth", "fern", "kite", "old"])
        XCTAssertEqual(agents.map(\.group), [0, 1, 1, 2, 2, 3])
        XCTAssertEqual(agents.map(\.says), ["needs you: input needed", "working", "working", "replied", "running", "stopped"])
        XCTAssertEqual(agents.map(\.replied), [nil, nil, nil, 999_280, nil, nil])
        let reading = AgentsWidget.reading(AgentSummary(agents: agents), weekly: .notSetUp, now: Date(timeIntervalSince1970: 1_000_000))
        XCTAssertEqual(reading.rows[0].value, "5 agents (4 Claude Code, 1 Codex) · 1 needs you · 2 quiet · +1 stopped")
        XCTAssertEqual(reading.rows.dropFirst().dropLast().map { $0.label.isEmpty ? $0.value : $0.label },
                       ["tide", "ash", "moth", "Quiet", "fern", "kite", "Stopped", "old"])
        XCTAssertTrue(reading.rows[5].value.hasPrefix("replied 12m ago · Claude Code"), reading.rows[5].value)
        XCTAssertFalse(reading.rows.contains { $0.value.contains("idle") })
    }

    /// The fixture the mod's test draws is exactly what the helper would write. Delete it to write it again.
    func testTheCacheFixtureIsWhatTheHelperWrites() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/agents.cache.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let now = try encoder.encode(AgentCache.Contents(at: 1_000_000, agents: try scene())) + Data("\n".utf8)
        if !FileManager.default.fileExists(atPath: fixture.path) { try now.write(to: fixture) }
        XCTAssertEqual(String(decoding: try Data(contentsOf: fixture), as: UTF8.self), String(decoding: now, as: UTF8.self))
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
