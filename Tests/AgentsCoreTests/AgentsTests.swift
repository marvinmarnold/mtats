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
        XCTAssertEqual(summary.sessions.map(\.folder), ["hill", "kite", "paper-boat", "old"])
        XCTAssertEqual([summary.live, summary.processes, summary.waiting], [3, 5, 1])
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
        var cache = WeeklyLimit.Cache()
        func read(_ now: Double) -> WeeklyLimit { .read(folder: folder, cache: &cache, now: Date(timeIntervalSince1970: now)) }
        XCTAssertEqual(read(0), .notSetUp)
        try Data(#"{"reading":{"at":1}}"#.utf8).write(to: folder.appendingPathComponent("claude-a.json"))
        XCTAssertEqual(read(0), .notSetUp)
        try Data(#"{"reading":{"at":2,"weeklyPercent":37,"resetsAt":100}}"#.utf8).write(to: folder.appendingPathComponent("claude-b.json"))
        XCTAssertEqual(read(50), .at(percent: 37, resets: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(read(200), .stale)
        XCTAssertEqual(cache.opened, 0)
        // Too large, not a plain file, and a figure out of range.
        try Data((#"{"reading":{"at":9,"weeklyPercent":1,"resetsAt":100}}"# + String(repeating: " ", count: 70000)).utf8)
            .write(to: folder.appendingPathComponent("big.json"))
        XCTAssertEqual(mkfifo(folder.appendingPathComponent("pipe.json").path, 0o600), 0)
        try Data(#"{"reading":{"at":3,"weeklyPercent":250,"resetsAt":100}}"#.utf8).write(to: folder.appendingPathComponent("claude-c.json"))
        XCTAssertEqual(read(50), .at(percent: 100, resets: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(cache.opened, 1)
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

    /// A stand-in for `claude`: a script with this body.
    private func list(_ body: String, timeout: Double = 10, cap: Int = 1 << 20) throws -> [ListedAgent]? {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: script)
        defer { try? FileManager.default.removeItem(at: script) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return ClaudeAgents.list(binary: script.path, timeout: timeout, cap: cap)
    }

    func testTheCommandCanNeitherHangNorFlood() throws {
        let began = Date()
        XCTAssertEqual(try list("echo '[{}]'")?.count, 1)
        XCTAssertEqual(try list("sleep 8 & echo '[{}]'")?.count, 1)
        XCTAssertNil(try list("exec sleep 8", timeout: 0.5))
        XCTAssertNil(try list("exec yes", cap: 1000))
        XCTAssertNil(try list("echo '[]'; exit 1"))
        XCTAssertLessThan(-began.timeIntervalSinceNow, 6)
    }

    func testAListThatFailsIsDropped() {
        var listed: [ListedAgent]? = [ListedAgent(state: "blocked")]
        AgentsWidget.refresh(&listed, ask: false, binary: "/c") { _ in nil }
        XCTAssertEqual(listed?.count, 1)
        AgentsWidget.refresh(&listed, ask: true, binary: "/c") { _ in nil }
        XCTAssertNil(listed)
    }

    func testAGoneSessionDoesNotMarkTheMenuBar() {
        let gone = AgentSummary(sessions: [AgentSession(folder: "old", state: .needsYou, processes: 0)])
        let reading = AgentsWidget.reading(gone, weekly: .notSetUp)
        XCTAssertEqual(reading.lines, [])
        XCTAssertEqual(reading.severity, .normal)
        XCTAssertEqual(reading.rows[1], Row("old", "needs you · not running"))
    }

    func testAFolderNameNeverShowsTheHomeFolderOrControlCharacters() {
        XCTAssertEqual(folderName("/Users/someone/", home: "/Users/someone"), "~")
        XCTAssertEqual(folderName("/a/ki\u{1B}te\n\u{202E}/", home: "/h"), "kite")
        XCTAssertEqual(folderName("/a/" + String(repeating: "x", count: 90), home: "/h").count, 40)
    }

    func testAFolderIsNotAProgramAndTheTableHoldsThisProcess() {
        XCTAssertFalse(ClaudeAgents.isProgram("/usr/bin"))
        XCTAssertTrue(ClaudeAgents.isProgram("/bin/sh"))
        XCTAssertTrue(SystemProcesses().table().contains { $0.pid == getpid() })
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
