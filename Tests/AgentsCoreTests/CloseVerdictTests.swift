// SPDX-License-Identifier: MIT
import XCTest
@testable import AgentsCore
@testable import AgentsWidget

final class CloseVerdictTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 10_000)

    private func isSafe(_ text: String?, id: String = "a-1") throws -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        if let text { try Data(text.utf8).write(to: folder.appendingPathComponent(id)) }
        return CloseVerdict.isSafe(id, folder: folder, now: now)
    }

    private func file(_ verdict: String, at: Int = 9_990_000) -> String {
        #"{"id":"a-1","at":\#(at),"moved":0,"out":5,"close":{"verdict":"\#(verdict)","at":1}}"#
    }

    func testOnlyAFreshSafeToCloseCounts() throws {
        XCTAssertTrue(try isSafe(file("Safe to close")))
        XCTAssertFalse(try isSafe(file("Can be closed")))
        XCTAssertFalse(try isSafe(file("Keep open")))
        XCTAssertFalse(try isSafe(file("Safe to close", at: 9_000_000)), "stale")
        XCTAssertFalse(try isSafe(file("Safe to close", at: 99_000_000)), "from the future")
    }

    func testAMissingOrNonsenseFileSaysNothing() throws {
        XCTAssertFalse(try isSafe(nil))
        XCTAssertFalse(try isSafe(#"{"at":9990000,"out":5}"#), "an older mod")
        for text in ["", "nonsense", "[]", #"{"at":"x","close":{"verdict":"Safe to close"}}"#, #"{"at":9990000,"close":"Safe to close"}"#] {
            XCTAssertFalse(try isSafe(text), text)
        }
        XCTAssertFalse(try isSafe(file("Safe to close") + String(repeating: " ", count: 5000)), "too large")
        XCTAssertFalse(CloseVerdict.isSafe("../a", now: now))
    }

    func testTheRowAndTheHeadSayIt() {
        let agents = [AgentEntry(id: "a", name: "tide", state: .idle), AgentEntry(id: "b", name: "dune", state: .working)]
        let rows = AgentsWidget.reading(AgentSummary(agents: agents), weekly: .notSetUp, safe: ["a", "b"]).rows
        XCTAssertEqual(rows[0].value, "2 agents · 1 idle · 1 safe to close")
        XCTAssertTrue(rows[2].value.hasPrefix("Safe to close · "), rows[2].value)
        XCTAssertTrue(rows[4].value.hasPrefix("working · "), "only an idle one: \(rows[4].value)")
    }
}
