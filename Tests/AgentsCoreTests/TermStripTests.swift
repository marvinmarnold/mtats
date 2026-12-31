// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

/// All sessions here are made up.
final class TermStripTests: XCTestCase {
    private func item(_ n: Int, _ state: AgentState = .idle, name: String = "", window: String? = nil, job: String? = "j") -> TermItem {
        var i = TermItem(key: "k\(n)", tool: "claude", name: name.isEmpty ? "session-number-\(n)" : name, folder: "f", job: job,
                         window: window, windowIndex: window == nil ? nil : n, started: Double(n), state: state, subtasks: 0)
        i.number = n
        return i
    }

    func testStripFitsEveryWidthAndCount() {
        let states: [AgentState] = [.needsYou, .working, .idle, .idle]
        for width in [40, 80, 200] {
            for count in [0, 1, 3, 17] {
                let items = (0..<count).map { item($0 + 1, states[$0 % 4]) }
                let segments = Term.fold(items, current: min(count, 1), width: width)
                XCTAssertLessThanOrEqual(Bar.width(Term.line(segments)), width, "\(count) at \(width)")
                XCTAssertEqual(segments.last?.target, "new")
                let shown = segments.compactMap(\.item?.number)
                XCTAssertEqual(shown, shown.sorted())
                if count > 0 { XCTAssertTrue(shown.contains(1), "the one on screen is named") }
                let counted = segments.filter { $0.target == "list" }.compactMap { Int($0.text.dropFirst().prefix { $0.isNumber }) }
                XCTAssertEqual(shown.count + counted.reduce(0, +), count, "nobody is lost")
                // No working or waiting one is counted while an idle one still has its name.
                if segments.contains(where: { $0.text.hasSuffix(" *") && $0.item == nil }) {
                    XCTAssertTrue(segments.compactMap(\.item).allSatisfy { $0.state < .idle || $0.number == 1 })
                }
            }
        }
    }

    func testWideStripSaysItInWords() {
        var working = item(2, .working, name: "mtats")
        working.subtasks = 3
        let line = Term.line(Term.fold([item(1, .needsYou, name: "checkout"), working, item(3, name: "docs")], current: 3, width: 200))
        XCTAssertEqual(line, " 1 checkout ! needs you  2 mtats * 3 subtasks  3 docs  + new")
    }

    func testNoSessionIsCalledIdle() {
        let folded = Term.fold((1...9).map { item($0) }, current: 1, width: 60)
        XCTAssertTrue(Term.line(folded).contains(" quiet"), Term.line(folded))
        var one = item(1)
        XCTAssertEqual(one.stateWords, "at its prompt")
        one.says = "replied 12m ago"
        XCTAssertEqual(one.stateWords, "replied 12m ago")
    }

    func testMergeMatchesWindowsByJobAndByProcess() {
        let agents = [TermAgent(key: "a", name: "bg", job: "aaaa", pid: 500, started: 1),
                      TermAgent(key: "b", name: "here", pid: 300, started: 2),
                      TermAgent(key: "c", name: "away", pid: 900, started: 3)]
        let windows = [TermWindow(id: "@1", index: 1, pid: 100, job: "aaaa"), TermWindow(id: "@2", index: 2, pid: 200),
                       TermWindow(id: "@3", index: 3, pid: 400, name: "zsh", started: 4)]
        let items = Term.merge(agents: agents, windows: windows) { [300: 200, 200: 1, 900: 1][$0] }
        XCTAssertEqual(items.map(\.window), ["@1", "@2", nil, "@3"])
        XCTAssertEqual(items.map(\.elsewhere), [false, false, true, false])
    }

    func testNumbersNeverMoveAndSurviveBackgrounding() {
        let (first, book) = Term.number([item(2, name: "b"), item(1, name: "a")], book: [:], now: 0)
        XCTAssertEqual(first.map(\.name), ["a", "b"])
        var renamed = item(9, name: "a")
        renamed.key = "new-id"
        let (second, after) = Term.number([item(2, name: "b"), renamed, item(3, name: "c")], book: book, now: 1)
        XCTAssertEqual(second.map { "\($0.number) \($0.name)" }, ["1 a", "2 b", "3 c"])
        let (third, _) = Term.number([item(3, name: "c")], book: after, now: 2)
        XCTAssertEqual(third.map(\.number), [3])
    }

    func testNextThatNeedsYouGoesAround() {
        let items = [item(1, .needsYou), item(2), item(3, .needsYou), item(4, .needsYou, job: nil)]
        XCTAssertEqual(Term.nextNeedingYou(items, after: 1)?.number, 3)
        XCTAssertEqual(Term.nextNeedingYou(items, after: 3)?.number, 1)
        XCTAssertNil(Term.nextNeedingYou([item(2)], after: 2))
    }

    func testNamesCannotReachTmux() {
        let format = Term.format(Term.fold([item(1, name: "#(reboot) 50%")], current: 1, width: 80), colour: false)
        XCTAssertTrue(format.contains("##(reboot) 50%%"))
    }
}
