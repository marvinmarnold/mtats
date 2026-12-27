// SPDX-License-Identifier: MIT
import XCTest
import MTatsPluginKit
@testable import AgentsCore

private final class FakeProcesses: ProcessSource {
    var records: [Int32: (ProcessRecord, Double)] = [:]
    func set(_ pid: Int32, parent: Int32, cpu: Double = 0, name: String = "") {
        records[pid] = (ProcessRecord(pid: pid, ppid: parent, start: 1, uid: 7, name: name), cpu)
    }
    func table() -> [ProcessRecord] { records.values.map(\.0).sorted { $0.pid < $1.pid } }
    func usage(_ pid: Int32) -> ProcessUsage? { records[pid].map { ProcessUsage(ownMs: $0.1) } }
    func path(_ pid: Int32) -> String { "/x/claude" }
    func workingDirectory(_ pid: Int32) -> String? { "/made/up/paper-boat" }
}

final class AgentsTests: XCTestCase {
    private let fake = FakeProcesses()
    private lazy var census = AgentCensus(source: fake, roots: AgentRoots(claudeSessions: URL(fileURLWithPath: "/nowhere")), uid: 7)

    func testTheListIsReadWithoutItsNames() {
        let json = #"[{"pid":5,"cwd":"/a/kite","status":"busy","name":"secret"},{"cwd":"/a/hill","state":"blocked"},{"status":"idle"}]"#
        let agents = ClaudeAgents.parse(Data(json.utf8))
        XCTAssertEqual(agents?.map(\.agentState), [.working, .needsYou, .idle])
        XCTAssertNil(ClaudeAgents.parse(Data("error".utf8)))
    }

    func testTreesAreCountedAndTheOnesThatNeedYouComeFirst() {
        fake.set(20, parent: 1, cpu: 10)
        fake.set(21, parent: 20, cpu: 10)
        fake.set(30, parent: 1, cpu: 10)
        fake.set(40, parent: 1, name: "codex")
        fake.set(41, parent: 40, name: "codex")
        let listed = [ListedAgent(pid: 20, cwd: "/a/kite", status: "busy"), ListedAgent(pid: 30, cwd: "/a/hill", status: "waiting"),
                      ListedAgent(cwd: "/a/old", state: "blocked"), ListedAgent(cwd: "/a/done", state: "done")]
        var summary = census.count(listed: listed)
        XCTAssertEqual(summary.sessions.map(\.folder), ["hill", "old", "kite", "paper-boat"])
        XCTAssertEqual([summary.live, summary.processes, summary.waiting], [3, 5, 2])
        XCTAssertNil(summary.busiest)
        fake.set(21, parent: 20, cpu: 500)
        summary = census.count(listed: listed)
        XCTAssertEqual(summary.busiest, "kite")
    }

    func testClaudeIsFoundWithoutAShell() {
        XCTAssertEqual(ClaudeAgents.find(home: "/h", user: "u") { $0 == "/opt/homebrew/bin/claude" }, "/opt/homebrew/bin/claude")
        XCTAssertNil(ClaudeAgents.find(home: "/h", user: "u") { _ in false })
    }

    func testTheWeekIsNeverShownAsZeroWhenUnknown() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func read(_ now: Double) -> WeeklyLimit { .read(folder: folder, now: Date(timeIntervalSince1970: now)) }
        XCTAssertEqual(read(0), .notSetUp)
        try Data(#"{"reading":{"at":1}}"#.utf8).write(to: folder.appendingPathComponent("claude-a.json"))
        XCTAssertEqual(read(0), .notSetUp)
        try Data(#"{"reading":{"at":2,"weeklyPercent":37,"resetsAt":100}}"#.utf8).write(to: folder.appendingPathComponent("claude-b.json"))
        XCTAssertEqual(read(50), .at(percent: 37, resets: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(read(200), .stale)
    }

    func testTheLabelMarksASessionThatNeedsYou() {
        let waiting = AgentSummary(sessions: [AgentSession(folder: "hill", state: .needsYou, processes: 2)])
        let reading = AgentsWidget.reading(waiting, weekly: .at(percent: 37, resets: Date()))
        XCTAssertEqual(reading.lines, [Line("1 agent · 37%", icon: "exclamationmark.circle.fill")])
        XCTAssertEqual(reading.severity, .warning)
        XCTAssertEqual(reading.rows.first?.value, "1 session · 2 processes · 1 needs you")
        let none = AgentsWidget.reading(AgentSummary(sessions: []), weekly: .notSetUp)
        XCTAssertEqual(none.lines, [])
        XCTAssertFalse(none.rows.contains { $0.value.contains("%") })
    }

    func testWorkStartsOnlyFromACallAndItsResultComesAtALaterOne() {
        var jobs: [() -> Void] = [], asked: [Bool] = []
        let widget = AgentsWidget(gather: { asked.append($0); return Reading(lines: [Line("x")]) }, start: { jobs.append($0) })
        func call(_ at: Double, _ reason: SampleContext.Reason = .tick) -> Reading? {
            widget.sample(SampleContext(reason: reason, now: Date(timeIntervalSince1970: at), lowPower: false, lookupAllowed: false))
        }
        XCTAssertEqual(call(0)?.lines, [])
        _ = call(2)
        XCTAssertEqual(jobs.count, 1)
        jobs.removeFirst()()
        XCTAssertEqual(call(4)?.lines, [Line("x")])
        XCTAssertNil(call(5))
        jobs.removeFirst()()
        _ = call(30)
        jobs.removeFirst()()
        XCTAssertEqual(asked, [true, false, true])
    }
}
