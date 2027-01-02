// SPDX-License-Identifier: MIT
@testable import AgentsCore
import MTatsPluginKit
import XCTest
@testable import AgentsWidget

final class GoalTests: XCTestCase {
    private func agent(_ folder: String, _ name: String, _ state: AgentState) -> AgentEntry {
        var a = AgentEntry(id: name, name: name, state: state)
        a.cwd = "/code/" + folder
        return a
    }
    private let goal = Goal(goal: "Ship the beta", projects: ["demo-app"], lines: ["demo-app": "the sign-up flow"])

    func testAMissingOrWrongFileMeansNoGoal() {
        for text in ["", "no", "[]", #"{"goal":7,"projects":"a","lines":null}"#] {
            XCTAssertEqual(Goal.parse(Data(text.utf8)), Goal(), text)
        }
        XCTAssertEqual(Goal.parse(Data("{\"goal\":\"a\\u001b\\u202eb\"}".utf8)).goal, "a  b")
        XCTAssertEqual(Goal.parse(Data("{\"goal\":\"\(String(repeating: "x", count: 200))\"}".utf8)).goal.count, 120)
    }

    func testTheNextOneIsOfTheGoalFirst() {
        let blog = agent("blog", "post", .needsYou), app = agent("demo-app", "checkout", .needsYou)
        XCTAssertEqual(goal.next([blog, app]), "checkout in demo-app needs you")
        XCTAssertEqual(goal.next([blog]), "post in blog needs you (off goal)")
        XCTAssertNil(goal.next([agent("blog", "post", .idle)]))
    }

    func testThreadsOfTheGoalComeFirstAndNoMoreThanSix() {
        let threads = goal.threads([agent("blog", "post draft", .idle), agent("demo-app", "a", .needsYou), agent("demo-app", "b", .working)], ended: ["demo-app": 2])
        XCTAssertEqual(threads.map(\.folder), ["demo-app", "blog"])
        XCTAssertEqual(threads[0].words, "the sign-up flow · 1 waits · 1 working · 2 ended today")
        XCTAssertEqual(threads[1].words, "off goal · post draft · 1 idle")
        XCTAssertEqual(goal.threads((0..<9).map { agent("p\($0)", "x\($0)", .idle) }).count, 6)
    }

    func testThePanelStartsWithTheGoalOrSaysHowToSetOne() {
        let summary = AgentSummary(agents: [agent("demo-app", "checkout", .needsYou)])
        let rows = AgentsWidget.reading(summary, weekly: .notSetUp, hype: false, goal: goal).rows
        XCTAssertEqual(Array(rows.prefix(3)), [Row("Goal", "Ship the beta"), Row("Next", "checkout in demo-app needs you"), Row("demo-app", "the sign-up flow · 1 waits")])
        let none = AgentsWidget.reading(summary, weekly: .notSetUp, hype: false, goal: Goal()).rows
        XCTAssertEqual(none[1], Row("Goal", "none. In Claude Code: /mtats goal <sentence>"))
    }
}
