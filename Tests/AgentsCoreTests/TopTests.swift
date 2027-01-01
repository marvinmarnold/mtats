// SPDX-License-Identifier: MIT
import AgentsCore
import XCTest
@testable import mtats_agent

final class TopTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func screen(_ rows: [TopRow]) -> TopScreen {
        var s = TopScreen()
        s.host = "a-studio-with-a-very-long-name"
        s.readings.cpu = 0.23
        s.readings.history = [0.1, 0.5, 0.9, 1]
        (s.readings.memoryUsed, s.readings.memoryTotal) = (20 << 30, 32 << 30)
        (s.readings.diskFree, s.readings.diskTotal) = (212 << 30, 1000 << 30)
        s.readings.booted = now.addingTimeInterval(-6 * 86400)
        s.readings.busiest = [AppUse("node", cpu: 41), AppUse("swift-build", cpu: 22)]
        s.readings.biggest = [AppUse("Xcode", memory: 6 << 30)]
        (s.rows, s.week, s.weekResets, s.stopped) = (rows, 48, now.addingTimeInterval(200_000), 2)
        s.notice = "claude did not answer"
        return s
    }

    private func rows(_ waiting: Int, _ working: Int, _ idle: Int) -> [TopRow] {
        let states = Array(repeating: AgentState.needsYou, count: waiting) + Array(repeating: .working, count: working)
            + Array(repeating: .idle, count: idle)
        // Numbers run against the order, as they do when an old session starts to wait.
        return states.enumerated().map { i, state in
            TopRow(number: states.count - i, name: "a rather long session name 漢字 \(i)", state: state,
                   waitingFor: state == .needsYou ? "permission prompt" : nil, subtasks: i % 2, started: now.timeIntervalSince1970 - 3600,
                   cpu: 12, memory: 1 << 30)
        }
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
        let (all, none) = TopLayout.fold(rows(2, 3, 2), room: 7)
        XCTAssertEqual(all.map(\.state), [.needsYou, .needsYou, .working, .working, .working, .idle, .idle])
        XCTAssertNil(none)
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
    }

    func testPlainFormIsASCIIWithoutEscapeCodes() {
        var s = screen(rows(1, 1, 20))
        s.plain = true
        let text = TopLayout.lines(s, width: 80, height: nil, now: now).joined(separator: "\n")
        XCTAssertTrue(text.unicodeScalars.allSatisfy { $0 == "\n" || ($0.value >= 32 && $0.value < 127) }, text)
        XCTAssertEqual(text.components(separatedBy: "idle").count, 22, "every session")
        XCTAssertFalse(text.contains("q quit"))
    }

    func testColourOnlyForStateAndCanBeOff() {
        var s = screen([TopRow(number: 1, name: "a", state: .working)])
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
        Thread.sleep(forTimeInterval: 0.6)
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

    func testTheShortNameIsMadeKeptRefusedAndRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("top-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let taken = folder + "/taken", free = folder + "/free"
        for f in [taken, free] { try FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true) }
        try Data("mine".utf8).write(to: URL(fileURLWithPath: taken + "/mtats"))
        let places = [folder + "/missing", taken, free], path = places.joined(separator: ":")
        XCTAssertTrue(TopLink.make(to: "/h", path: path, places: places, apply: false).hasSuffix("-> /h"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: free + "/mtats"))
        XCTAssertTrue(TopLink.make(to: "/h", path: path, places: places, apply: true).contains("ready"))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: free + "/mtats"), "/h")
        XCTAssertTrue(TopLink.make(to: "/h", path: path, places: places, apply: true).contains("already"))
        TopLink.remove(to: "/other", places: places)
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: free + "/mtats"))
        TopLink.remove(to: "/h", places: places)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: free + "/mtats"))
        XCTAssertEqual(try String(contentsOfFile: taken + "/mtats", encoding: .utf8), "mine")
        XCTAssertTrue(TopLink.make(to: "/h", path: "/usr/bin", places: places, apply: true).contains("no folder"))
    }
}
