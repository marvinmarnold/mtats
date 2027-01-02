// SPDX-License-Identifier: MIT
import XCTest
import MTatsPluginKit
@testable import AgentsCore
@testable import AgentsWidget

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
    private lazy var census = AgentCensus(source: fake, roots: AgentRoots(claudeSessions: URL(fileURLWithPath: "/nowhere")), uid: 7,
                                          agy: { _ in nil }, subtasks: { _ in 0 })

    func testTheListIsReadWithItsNamesAndWhatItWaitsFor() {
        let json = #"[{"pid":5,"cwd":"/a/kite","status":"busy","name":"tide"},{"cwd":"/a/hill","state":"blocked"},{"status":"waiting","waitingFor":"input needed"}]"#
        let agents = ClaudeAgents.parse(Data(json.utf8))
        XCTAssertEqual(agents?.map(\.agentState), [.working, .needsYou, .needsYou])
        XCTAssertEqual(agents?.first?.name, "tide")
        XCTAssertEqual(agents?.last?.waitingFor, "input needed")
        XCTAssertNil(ClaudeAgents.parse(Data("error".utf8)))
    }

    func testTheLiveOnesThatNeedYouComeFirstAndTheBusiestIsNamed() {
        fake.set(20, parent: 1, cpu: 10)
        fake.set(21, parent: 20, cpu: 10)
        fake.set(30, parent: 1, cpu: 10)
        fake.set(40, parent: 1, name: "codex")
        fake.set(41, parent: 40, name: "codex")
        let listed = [ListedAgent(pid: 20, status: "busy", name: "kite"), ListedAgent(pid: 30, status: "waiting", name: "hill"),
                      ListedAgent(state: "blocked", id: "old", name: "old")]
        var summary = census.count(listed: listed)
        XCTAssertEqual(summary.agents.map(\.name), ["hill", "kite", "paper-boat", "old"])
        XCTAssertEqual(AgentList.totals(summary.agents), AgentTotals(live: 3, waiting: 1, stopped: 1))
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
        try Data(#"{"reading":{"at":3,"limitAt":3,"weeklyPercent":250,"resetsAt":100}}"#.utf8).write(to: folder.appendingPathComponent("claude-c.json"))
        XCTAssertEqual(read(50), .at(percent: 100, resets: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(cache.opened, 1)
    }

    func testTheWeekIsJudgedByItsPace() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func out(_ percent: Double, left hours: Double) -> Bool {
            WeeklyLimit.at(percent: percent, resets: now + hours * 3600).runsOut(now: now)
        }
        XCTAssertFalse(out(84, left: 3.8), "86% at the end")
        XCTAssertTrue(out(84, left: 48))
        XCTAssertFalse(out(49, left: 84))
        XCTAssertTrue(out(50, left: 84))
        XCTAssertFalse(out(10, left: 167), "one busy hour is no pace")
        XCTAssertTrue(out(15, left: 167))
        XCTAssertTrue(out(100, left: 1))
        XCTAssertFalse(WeeklyLimit.stale.runsOut(now: now))
        // "runs short" now includes the ETA; the exact format depends on system locale but includes the weekday
        let rows84 = AgentsWidget.reading(AgentSummary(agents: []), weekly: .at(percent: 84, resets: now + 84 * 3600), now: now).rows
        let week84 = rows84.first { $0.label == "Claude week" }?.value ?? ""
        XCTAssertTrue(week84.hasPrefix("84%, runs short "), week84)
        XCTAssertTrue(week84.contains("on track 50%"), week84)
        let rows3 = AgentsWidget.reading(AgentSummary(agents: []), weekly: .at(percent: 84, resets: now + 3.36 * 3600), now: now).rows
        XCTAssertTrue(rows3.contains(Row("Claude week", "84%, on track 98%", fraction: 0.84)))
    }

    func testTheLabelMarksASessionThatNeedsYou() {
        var waiting = AgentEntry(id: "a", name: "tide", state: .needsYou, subtasks: 2)
        (waiting.cwd, waiting.waitingFor, waiting.started) = ("/a/hill", "input needed", 100)
        let reading = AgentsWidget.reading(AgentSummary(agents: [waiting]), weekly: .at(percent: 37, resets: Date()),
                                           now: Date(timeIntervalSince1970: 7300))
        XCTAssertEqual(reading.lines, [Line("● 1  1 · 37%")])
        XCTAssertEqual(reading.severity, .warning)
        XCTAssertEqual(reading.rows.first?.value, "1 agent · 1 needs you")
        XCTAssertEqual(reading.rows[1], Row("", "Needs you"))
        XCTAssertEqual(reading.rows[2], Row("tide", "needs you: input needed · Claude Code · 2 subtasks · hill · 2h"))
        let none = AgentsWidget.reading(AgentSummary(agents: []), weekly: .notSetUp)
        XCTAssertEqual(none.lines, [])
        XCTAssertFalse(none.rows.contains { $0.value.contains("%") })
        XCTAssertFalse(none.rows.contains { $0.value.contains("Weekly limit") })
        XCTAssertTrue(AgentsWidget.reading(AgentSummary(agents: []), weekly: .stale).rows.contains { $0.value.hasPrefix("Weekly limit: a new week") })
    }

    func testTheBarKeepsItsNumbersAndMarksWhoNeedsYou() {
        func lines(_ states: [AgentState]) -> [Line] {
            let agents = states.enumerated().map { AgentEntry(id: "a\($0.offset)", name: "tide", state: $0.element) }
            return AgentsWidget.reading(AgentSummary(agents: agents), weekly: .at(percent: 37, resets: Date()), score: 5).lines
        }
        XCTAssertEqual(lines([.working, .idle]), [Line("2 · 37% · " + TokenScore.short(5))])
        XCTAssertEqual(lines([.needsYou, .idle]), [Line("● 1  2 · 37% · " + TokenScore.short(5))])
        XCTAssertEqual(lines([.needsYou, .needsYou, .idle]), [Line("● 2  3 · 37% · " + TokenScore.short(5))])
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

    func testClaudeIsStartedOnlyWhenTheListMayHaveChanged() {
        var gate = ClaudeAgents.Gate()
        func passes(_ stamp: String, _ at: Double, anyway: Bool = false) -> Bool {
            gate.passes([stamp], now: Date(timeIntervalSince1970: at), anyway: anyway)
        }
        XCTAssertTrue(passes("a", 0))
        XCTAssertFalse(passes("a", 30))
        XCTAssertTrue(passes("b", 60))
        XCTAssertTrue(passes("b", 90, anyway: true))
        XCTAssertFalse(passes("b", 380))
        XCTAssertTrue(passes("b", 390))
    }

    func testTheStampChangesWithASessionsFileAndAJobsState() throws {
        let claude = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: claude) }
        for folder in ["sessions", "jobs/ab"] {
            try FileManager.default.createDirectory(at: claude.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        XCTAssertEqual(ClaudeAgents.stamp(claude: claude), [])
        let session = claude.appendingPathComponent("sessions/\(getpid()).json")
        try Data("{}".utf8).write(to: session)
        let one = ClaudeAgents.stamp(claude: claude)
        XCTAssertEqual(one.count, 1)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 5)], ofItemAtPath: session.path)
        let two = ClaudeAgents.stamp(claude: claude)
        XCTAssertNotEqual(one, two)
        try Data("{}".utf8).write(to: claude.appendingPathComponent("jobs/ab/state.json"))
        XCTAssertEqual(ClaudeAgents.stamp(claude: claude).count, 2)
    }

    func testOnlyTheRunningSessionsFilesAreReadAndOnlyAWaitingOneCounts() throws {
        let claude = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: claude) }
        let sessions = claude.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        var opened: [String] = []
        func waiting() -> [String: Double?] {
            ClaudeAgents.waiting(claude: claude) {
                opened.append(($0 as NSString).lastPathComponent)
                return FileManager.default.contents(atPath: $0)
            }
        }
        XCTAssertEqual(waiting(), [:])
        // Typed by hand, never a copy of a real file.
        let mine = "\(getpid()).json", parent = "\(getppid()).json"
        func write(_ name: String, _ text: String) throws {
            try Data(text.utf8).write(to: sessions.appendingPathComponent(name))
        }
        try write(mine, #"{"sessionId":"made-up","status":"waiting","statusUpdatedAt":5000}"#)
        try write(parent, #"{"sessionId":"other","status":"busy","statusUpdatedAt":5000}"#)
        for name in ["999999999.json", "\(getpid()).key", "notes.json"] { try write(name, #"{"sessionId":"x","status":"waiting"}"#) }
        XCTAssertEqual(waiting(), ["made-up": 5])
        XCTAssertEqual(opened.sorted(), [mine, parent].sorted())
        try write(mine, #"{"sessionId":"made-up","status":"waiting"}"#)
        XCTAssertEqual(waiting(), ["made-up": nil])
        for broken in ["{", #"{"sessionId":"made-up"}"#, #"{"sessionId":"made-up","status":"waiting","statusUpdatedAt":"x"}"#] {
            try write(mine, broken)
            XCTAssertEqual(waiting(), [:], broken)
        }
        // One caught half written is read once more.
        var halves = ["{", #"{"sessionId":"made-up","status":"waiting","statusUpdatedAt":5000}"#]
        try FileManager.default.removeItem(at: sessions.appendingPathComponent(parent))
        XCTAssertEqual(ClaudeAgents.waiting(claude: claude) { _ in Data(halves.removeFirst().utf8) }, ["made-up": 5])
    }

    func testAChangeInWhoWaitsAsksAtOnceAndNothingElseDoes() {
        var gate = ClaudeAgents.Gate()
        func asks(_ waiting: Set<String>?, _ at: Double, due: Bool = false) -> Bool {
            gate.asks(due: due, waiting: waiting, stamp: ["a"], at: Date(timeIntervalSince1970: at), anyway: false)
        }
        XCTAssertTrue(asks([], 0, due: true))
        XCTAssertFalse(asks([], 5))
        XCTAssertTrue(asks(["s"], 10))
        XCTAssertFalse(asks(["s"], 15))
        XCTAssertFalse(asks(["s"], 40, due: true))
        XCTAssertFalse(asks(nil, 45))
        XCTAssertTrue(asks([], 50))
        XCTAssertFalse(asks(["t"], 55), "held: one such ask in 10 s")
        XCTAssertTrue(asks(["t"], 61))
        gate.seen = ["old"]
        XCTAssertTrue(asks([], 90, due: true), "asked at the widget's own pace")
        XCTAssertTrue(asks(["u"], 95), "which holds no change back")
    }

    func testAWaitingRowSaysHowLongItHasWaited() {
        var waiting = AgentEntry(id: "a", name: "tide", state: .needsYou)
        (waiting.cwd, waiting.waitingFor, waiting.started) = ("/a/hill", "input needed", 100)
        func row(_ since: [String: Double?]) -> String {
            AgentsWidget.reading(AgentSummary(agents: [waiting]), weekly: .notSetUp, waiting: since,
                                 now: Date(timeIntervalSince1970: 7300)).rows[2].value
        }
        XCTAssertEqual(row(["a": 7060]), "needs you: input needed · waiting 4m · Claude Code · hill")
        XCTAssertEqual(row(["a": nil]), "needs you: input needed · Claude Code · hill · 2h")
        XCTAssertEqual(row([:]), "needs you: input needed · Claude Code · hill · 2h")
    }

    func testAListThatFailsIsDropped() {
        var listed: [ListedAgent]? = [ListedAgent(state: "blocked")]
        AgentsWidget.refresh(&listed, ask: false, binary: "/c") { _ in nil }
        XCTAssertEqual(listed?.count, 1)
        AgentsWidget.refresh(&listed, ask: true, binary: "/c") { _ in nil }
        XCTAssertNil(listed)
    }

    func testAStoppedOneIsCountedApartAndDoesNotMarkTheMenuBar() {
        var gone = AgentEntry(id: "old", name: "old", state: .idle, live: false)
        gone.cwd = "/a/fern"
        let reading = AgentsWidget.reading(AgentSummary(agents: [gone]), weekly: .notSetUp)
        XCTAssertEqual(reading.lines, [])
        XCTAssertEqual(reading.severity, .normal)
        XCTAssertEqual(reading.rows[0], Row("", "None running · +1 stopped"))
        XCTAssertEqual(reading.rows[1], Row("", "Stopped, waiting for an answer"))
        XCTAssertEqual(reading.rows[2], Row("old", "stopped · Claude Code · fern"))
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

    func testHeadingsStandOverTheGroupsAndHypeModeOnlyAddsWords() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let agents = AgentList.sorted([AgentEntry(id: "a", name: "tide", state: .idle), AgentEntry(id: "b", name: "dune", state: .working),
                                       AgentEntry(id: "c", name: "moth", state: .running), AgentEntry(id: "d", name: "kite", state: .needsYou),
                                       AgentEntry(id: "e", name: "fern", state: .working)])
        func rows(_ hype: Bool) -> [Row] {
            AgentsWidget.reading(AgentSummary(agents: agents), weekly: .at(percent: 42, resets: now + 7 * 86400 * 0.7), now: now, hype: hype).rows
        }
        let plain = rows(false), hyped = rows(true)
        XCTAssertEqual(plain.filter { $0.link == nil && $0.label.isEmpty }.map(\.value).dropFirst(),
                       ["Needs you", "Working", "Idle", "Running", "42% used, 30% of the week gone"])
        XCTAssertEqual(plain.count, hyped.count)
        for (off, on) in zip(plain, hyped) {
            XCTAssertEqual(off.label, on.label)
            XCTAssertTrue(on.value.hasPrefix(off.value), on.value)
            if off.link != nil || off.fraction != nil { XCTAssertEqual(off, on) }
        }
        for heading in hyped[1...].filter({ $0.label.isEmpty && !$0.value.contains("%") }) {
            XCTAssertTrue(heading.value.count <= 48 && !heading.value.contains { $0.isNumber || ".…".contains($0) }, heading.value)
        }
    }

    func testWorkStartsOnlyFromACallAndItsResultIsPostedAsItLands() {
        var jobs: [() -> Void] = [], asked: [Bool] = [], landed: [[Line]?] = []
        let widget = AgentsWidget(gather: { ask, _ in asked.append(ask); return Reading(lines: [Line("x")]) }, start: { jobs.append($0) })
        func call(_ at: Double, _ reason: SampleContext.Reason = .tick) -> Reading? {
            widget.sample(SampleContext(reason: reason, now: Date(timeIntervalSince1970: at), lowPower: false, lookupAllowed: false))
        }
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("com.mtats.landed"), object: widget, queue: nil) {
            landed.append(($0.userInfo?["reading"] as? Reading)?.lines)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        XCTAssertEqual(call(0)?.lines, [])
        _ = call(2)
        XCTAssertEqual(jobs.count, 1)
        jobs.removeFirst()()
        XCTAssertEqual(landed, [[Line("x")]])
        XCTAssertNil(call(4), "a call does not hand the posted reading over again")
        XCTAssertNil(call(5))
        jobs.removeFirst()()
        _ = call(30)
        jobs.removeFirst()()
        XCTAssertEqual(asked, [true, false, true])
    }
}
