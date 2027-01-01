// SPDX-License-Identifier: MIT
import AgentsCore
import XCTest
@testable import mtats_agent

final class TopTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func screen(_ rows: [AgentEntry]) -> TopScreen {
        var s = TopScreen()
        s.host = "a-studio-with-a-very-long-name"
        s.readings.cpu = 0.23
        s.readings.history = [0.1, 0.5, 0.9, 1]
        (s.readings.memoryUsed, s.readings.memoryTotal) = (20 << 30, 32 << 30)
        (s.readings.diskFree, s.readings.diskTotal) = (212 << 30, 1000 << 30)
        s.readings.booted = now.addingTimeInterval(-6 * 86400)
        s.readings.busiest = [AppUse("node", cpu: 41), AppUse("swift-build", cpu: 22)]
        (s.rows, s.week, s.stopped) = (rows, 48, 2)
        s.notice = "claude did not answer"
        return s
    }

    private func agent(_ id: String, _ state: AgentState, name: String? = nil, started: Double = 0, live: Bool = true) -> AgentEntry {
        var a = AgentEntry(id: id, name: name ?? "a rather long session name 漢字 \(id)", state: state, live: live)
        a.started = started > 0 ? started : now.timeIntervalSince1970 - 3600
        a.waitingFor = state == .needsYou ? "permission prompt" : nil
        return a
    }

    private func rows(_ waiting: Int, _ working: Int, _ idle: Int) -> [AgentEntry] {
        let states = Array(repeating: AgentState.needsYou, count: waiting) + Array(repeating: .working, count: working)
            + Array(repeating: .idle, count: idle)
        return states.enumerated().map { agent("\($0)", $1) }
    }

    private func bare(_ line: String) -> String { line.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression) }

    func testNoLineTooWideAndNoScreenTooHigh() {
        for (width, height) in [30, 40, 45, 55, 100].flatMap({ w in [12, 20, 24, 30].map { (w, $0) } }) {
            var s = screen(rows(2, 6, 12))
            for message in [nil, "checkout runs in a window on the Mac. Start agents in mtats term, or send one to the background with /bg, to reach them from here."] {
                s.message = message
                let lines = TopLayout.lines(s, width: width, height: height, now: now)
                XCTAssertLessThanOrEqual(lines.count, height, "\(width)x\(height)")
                for line in lines { XCTAssertLessThanOrEqual(Bar.width(bare(line)), width, "\(width)x\(height): \(bare(line))") }
            }
        }
    }

    func testWaitingFirstIdleFoldedFirstWaitingNeverFolded() {
        XCTAssertNil(TopLayout.fold(rows(2, 3, 2), room: 7).folded)
        let (shown, folded) = TopLayout.fold(rows(2, 3, 5), room: 7)
        XCTAssertEqual(shown.count, 6)
        XCTAssertEqual(folded, "+4 idle")
        let (few, more) = TopLayout.fold(rows(4, 6, 5), room: 6)
        XCTAssertEqual(few.filter { $0.state == .needsYou }.count, 4)
        XCTAssertEqual(more, "+5 working  +5 idle")
        let text = TopLayout.lines(screen(rows(2, 3, 2)), width: 45, height: 30, now: now).map(bare)
        XCTAssertTrue(text.contains { $0.contains("! permission") })
        XCTAssertTrue(text.contains { $0.hasPrefix("2 need you   3 working   2 idle") && $0.hasSuffix("week 48%") })
        XCTAssertEqual(text.last, "1-9 open   Enter next waiting   q quit")
        // A phone with the keyboard up still shows ten.
        let low = TopLayout.lines(screen(rows(2, 8, 0)), width: 45, height: 24, now: now).map(bare)
        XCTAssertEqual(low.filter { $0.contains("! ") || $0.contains("* ") }.count, 10)
        XCTAssertEqual(TopLayout.frame(screen(rows(1, 1, 20)), width: 45, height: 16, now: now).rows, 4)
        // The numbers run down the screen, and only nine have one.
        let many = TopLayout.lines(screen(rows(1, 11, 0)), width: 45, height: 40, now: now).map(bare)
        let numbers = many.filter { $0.contains("! ") || $0.contains("* ") }.map { String($0.prefix(4)).trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(numbers, (1...9).map(String.init) + ["", "", ""])
    }

    func testARowKeepsItsNumberUntilAStateChanges() {
        let a = agent("a", .working, started: 3), b = agent("b", .working, started: 2), c = agent("c", .idle, started: 1)
        let first = TopLayout.order([a, b, c, agent("gone", .idle, live: false)], previous: [])
        XCTAssertEqual(first.map(\.id), ["b", "a", "c"])
        // Nothing changed, whatever order the list comes in, and a new one goes to the end of its group.
        let d = agent("d", .working, started: 1)
        XCTAssertEqual(TopLayout.order([c, d, a, b], previous: first.map(\.id)).map(\.id), ["b", "a", "d", "c"])
        var waits = a
        waits.state = .needsYou
        XCTAssertEqual(TopLayout.order([waits, b, c], previous: first.map(\.id)).map(\.id), ["a", "b", "c"])
    }

    func testADigitRightAfterTheRowsMovedIsIgnored() {
        let list = rows(1, 1, 0)
        XCTAssertNil(TopLayout.choice(digit: 1, rows: list, sinceMoved: 0.3))
        XCTAssertEqual(TopLayout.choice(digit: 2, rows: list, sinceMoved: 0.6)?.id, "1")
        XCTAssertNil(TopLayout.choice(digit: 3, rows: list, sinceMoved: 9))
    }

    func testNoControlCharacterOfANameReachesTheTerminal() {
        var s = screen([agent("a", .needsYou, name: "x\u{1B}]52;c;AAAA\u{7}\u{1B}[2J\u{9B}31m\u{202E}y\r\nz")])
        s.rows?[0].waitingFor = "\u{1B}[8m\u{200F}\u{2028} prompt"
        s.host = "h\u{1B}[31m"
        s.readings.busiest = [AppUse("\u{1B}]0;t\u{7}", cpu: 2)]
        s.message = "x\u{1B}[2J runs in a window"
        s.colour = false
        for width in [45, 100] {
            let text = TopLayout.lines(s, width: width, height: 30, now: now).joined()
            XCTAssertTrue(text.unicodeScalars.allSatisfy { $0.properties.generalCategory != .control && ![0x200F, 0x2028, 0x202E].contains($0.value) }, text.debugDescription)
        }
    }

    func testPlainFormIsASCIIWithoutEscapeCodes() {
        var s = screen(rows(1, 1, 20))
        s.plain = true
        let text = TopLayout.lines(s, width: 80, height: nil, now: now).joined(separator: "\n")
        XCTAssertTrue(text.unicodeScalars.allSatisfy { $0 == "\n" || ($0.value >= 32 && $0.value < 127) }, text)
        XCTAssertEqual(text.components(separatedBy: "a rather").count, 23, "every session")
        XCTAssertFalse(text.contains("q quit"))
    }

    func testColourOnlyForStateAndCanBeOff() {
        var s = screen([agent("a", .working, name: "a")])
        XCTAssertTrue(TopLayout.lines(s, width: 45, height: 30, now: now).joined().contains("\u{1B}[32m"))
        XCTAssertFalse(TopLayout.lines(s, width: 45, height: 30, now: now).joined().contains("\u{1B}[31m"))
        s.readings.cpu = 0.95
        XCTAssertTrue(TopLayout.lines(s, width: 45, height: 30, now: now).joined().contains("\u{1B}[31m95%"))
        s.colour = false
        XCTAssertFalse(TopLayout.lines(s, width: 45, height: 30, now: now).joined().contains("\u{1B}"))
    }

    func testEachReadingForReal() {
        var sampler = TopSampler()
        sampler.sample()
        // The system may hand the same figures again within a second, so the second look comes after that.
        Thread.sleep(forTimeInterval: 1.1)
        sampler.sample()
        let r = sampler.readings
        XCTAssertTrue((0...1).contains(r.cpu ?? -1))
        XCTAssertGreaterThan(r.memoryUsed ?? 0, 0)
        XCTAssertLessThanOrEqual(r.memoryUsed ?? 0, r.memoryTotal ?? 0)
        XCTAssertGreaterThan(r.diskFree ?? 0, 0)
        XCTAssertGreaterThan(r.diskTotal ?? 0, r.diskFree ?? 0)
        XCTAssertLessThan(r.booted ?? .distantFuture, Date())
        XCTAssertFalse(r.busiest.isEmpty)
    }
}
