// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

/// All names and numbers here are made up.
final class BarTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private var plain: BarSettings { var s = BarSettings(); s.colour = false; return s }

    private var input: BarInput {
        BarInput(Data("""
        {"session_id":"s0","model":{"display_name":"Opus 4.8"},"effort":{"level":"high"},"context_window":{"used_percentage":42.6},
         "rate_limits":{"five_hour":{"used_percentage":31,"resets_at":1007800},"seven_day":{"used_percentage":18,"resets_at":1270000}}}
        """.utf8))
    }

    private func twelve(_ name: String = "api") -> [AgentEntry] {
        [AgentEntry(id: "s0", name: "mtats", state: .working, subtasks: 3),
         AgentEntry(id: "s1", name: "checkout", state: .needsYou),
         AgentEntry(id: "s2", name: name, state: .working)]
            + (3..<12).map { AgentEntry(id: "s\($0)", name: "idle-\($0)", state: .idle) }
    }

    private func lines(_ width: Int, agents: [AgentEntry] = [], subtasks: [String] = [], input i: BarInput? = nil,
                       settings: BarSettings? = nil) -> [String] {
        Bar.lines(input: i ?? input, agents: agents, here: "s0", subtasks: subtasks, settings: settings ?? plain, width: width, now: now)
    }

    func testEveryLineFitsEveryWidth() {
        let long = String(repeating: "a very long name ", count: 10) + "漢字🚀"
        for width in [40, 80, 200] {
            for agents in [[], [twelve()[0]], twelve(), twelve(long)] {
                let out = lines(width, agents: agents, subtasks: [long, long, long, long])
                XCTAssertLessThanOrEqual(out.count, 3)
                for line in out {
                    XCTAssertLessThanOrEqual(Bar.width(line), width, line)
                    XCTAssertFalse(line.contains("\n") || line.contains("\u{1B}"), line)
                }
            }
        }
    }

    func testTheSessionLine() {
        XCTAssertEqual(lines(200), ["Opus 4.8 high | context 42% | 5h 31% resets 2h10m | week 18% resets 3d3h"])
        XCTAssertEqual(lines(60), ["Opus 4.8 high | context 42% | 5h 31% 2h10m | week 18% 3d3h"])
    }

    func testBeforeTheFirstReplyNoLimitIsShown() {
        let early = BarInput(Data(#"{"model":{"display_name":"Opus"},"context_window":{"used_percentage":null}}"#.utf8))
        XCTAssertEqual(lines(80, input: early), ["Opus"])
        XCTAssertEqual(lines(80, input: BarInput(Data("not json".utf8))), [])
        var weekOnly = early
        weekOnly.weekly = Limit(7)
        XCTAssertEqual(lines(80, input: weekOnly), ["Opus | week 7%"])
    }

    func testNoneOneAndTwelveSessions() {
        XCTAssertEqual(lines(120).count, 1)
        XCTAssertEqual(lines(120, agents: [twelve()[0]]).count, 1)
        XCTAssertEqual(lines(120, agents: twelve())[1],
                       "12 agents  ! checkout needs you  * api working  * mtats working, 3 subtasks (here)  +9 idle")
        XCTAssertEqual(lines(80, agents: twelve())[1], "12 agents  ! checkout needs you  * mtats working, 3 subtasks (here)  +10")
        let narrow = lines(40, agents: twelve())[1]
        XCTAssertTrue(narrow.hasPrefix("12 agents"), narrow)
        XCTAssertTrue(lines(80, agents: twelve())[1].contains("(here)"))
    }

    func testSubtasksOnlyWhenThereAreSome() {
        XCTAssertEqual(lines(200, subtasks: ["review diff"]).last, "1 subtask: review diff")
        XCTAssertEqual(lines(200, subtasks: ["a", "b", "c", "d", "e"]).last, "5 subtasks: a | b | c  +2")
    }

    func testSettingsAndColour() {
        let s = BarSettings(Data(#"{"lines":["agents"],"colour":false,"nameLength":4}"#.utf8))
        XCTAssertEqual(lines(200, agents: Array(twelve().prefix(2)), settings: s), ["2 agents  ! che… needs you  * mta… working, 3 subtasks (here)"])
        XCTAssertTrue(lines(200, settings: BarSettings())[0].hasPrefix("Opus"))
        XCTAssertTrue(lines(200, agents: twelve(), settings: BarSettings())[1].contains("\u{1B}["))
        XCTAssertEqual(BarSettings(Data("broken".utf8)), BarSettings())
    }

    func testControlCharactersNeverReachTheTerminal() {
        let out = lines(200, agents: twelve("a\u{1B}[2Jb\nc"))[1]
        XCTAssertFalse(out.contains("\u{1B}") || out.contains("\n"))
    }

    func testAntigravityInput() {
        let i = BarInput(Data("""
        {"product":"antigravity","session_id":"c-1","model":{"display_name":"Gemini","effort":"low"},"agent_state":"tool_use",
         "quota":{"gemini-weekly":{"remaining_fraction":0.75}},"subagents":[{"name":"finder","role":"search","status":"running"},
         {"name":"done","status":"completed"}],"cwd":"/made/up/kite"}
        """.utf8))
        XCTAssertEqual(i.weekly, Limit(25))
        XCTAssertNil(i.fiveHour)
        XCTAssertEqual(i.subtasks, ["finder (search)"])
        XCTAssertEqual(AgyState(i).state, .working)
        XCTAssertEqual(AgyState(i).folder, "kite")
    }

    func testThoseThatNeedYouAreNamedFirstAt80Columns() {
        var agents = [AgentEntry(id: "me", name: "a-long-working-session", state: .working, subtasks: 12)]
        agents += (1...3).map { AgentEntry(id: "w\($0)", name: "waiting-\($0)", state: .needsYou, subtasks: 9) }
        agents += (1...9).map { AgentEntry(id: "i\($0)", name: "idle-\($0)", state: .idle) }
        var settings = BarSettings()
        (settings.lines, settings.colour) = (["agents"], false)
        let line = Bar.lines(input: BarInput(), agents: agents, here: "me", subtasks: [], settings: settings, width: 74,
                             now: Date(timeIntervalSince1970: 0))[0]
        for n in 1...3 { XCTAssertTrue(line.contains("! waiting-\(n)"), line) }
        XCTAssertLessThanOrEqual(Bar.width(line), 74)
        XCTAssertFalse(line.contains("…"), line)
    }
}

final class BarLinkTests: XCTestCase {
    func test_linksTakeNoColumns() {
        let agents = ["898d1332-085f-4ff2-84d3-5096871bdbc0", "256c8b81-7b85-402c-843b-8c82d07eb5f8"]
            .map { AgentEntry(id: $0, name: "a session with a long name", state: .working) }
        var settings = BarSettings()
        settings.lines = ["agents"]
        for width in [20, 40, 120] {
            func draw(_ links: Bool) -> [String] {
                settings.links = links
                return Bar.lines(input: BarInput(), agents: agents, here: nil, subtasks: [], settings: settings, width: width, now: Date())
            }
            let linked = draw(true)
            let stripped = linked.map { $0.replacingOccurrences(of: "\u{1B}\\]8;;[^\u{1B}]*\u{1B}\\\\", with: "", options: .regularExpression) }
            XCTAssertEqual(stripped, draw(false), "width \(width)")
            if width == 120 { XCTAssertTrue(linked[0].contains("mtats://agent/898d1332-085f-4ff2-84d3-5096871bdbc0")) }
        }
    }
}
