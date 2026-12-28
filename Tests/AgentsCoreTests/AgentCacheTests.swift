// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

final class AgentCacheTests: XCTestCase {
    private var folder: URL!
    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testTheStatesOfTheDocumentedFields() {
        let rows = Data("""
        [{"sessionId":"a","pid":1,"status":"waiting","cwd":"/x/kite"},{"sessionId":"b","pid":2,"status":"busy","state":"working","name":"tide"},
         {"sessionId":"c","pid":3,"status":"idle","state":"working","name":"moth"},{"sessionId":"d","state":"blocked","name":"fern"}]
        """.utf8)
        let out = AgentCache.claudeEntries(rows) { _ in 2 }
        XCTAssertEqual(out.map(\.state), [.needsYou, .working, .working, .idle])
        XCTAssertEqual(out.map(\.name), ["kite", "tide", "moth", "fern"])
        XCTAssertEqual(out.map(\.subtasks), [2, 2, 2, 0])
        XCTAssertEqual(out.map(\.live), [true, true, true, false])
        XCTAssertEqual(AgentCache.claudeEntries(Data(), subtasks: { _ in 0 }), [])
    }

    func testItIsRebuiltAtMostEveryFiveSeconds() {
        let cache = AgentCache(folder: folder)
        var calls = 0
        func refresh(_ at: Double) { cache.refresh(now: Date(timeIntervalSince1970: at)) { calls += 1; return [] } }
        refresh(100); refresh(103)
        XCTAssertEqual(calls, 1)
        refresh(105)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(cache.read()?.at, 105)
    }

    func testOnlyOneRefreshRunsAtATime() {
        let cache = AgentCache(folder: folder)
        var inner = true
        cache.refresh(now: Date(timeIntervalSince1970: 100)) {
            inner = cache.refresh(now: Date(timeIntervalSince1970: 100)) { [] }
            return []
        }
        XCTAssertFalse(inner)
    }

    func testRunningSubtasks() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in [("a", #"{"description":"read docs"}"#), ("b", #"{"description":"over","finished":true}"#), ("c", "{")] {
            try Data(text.utf8).write(to: folder.appendingPathComponent("agent-\(name).meta.json"))
        }
        XCTAssertEqual(Subtasks.running(in: folder, now: Date()), ["read docs"])
        XCTAssertEqual(Subtasks.running(in: folder, now: Date().addingTimeInterval(3600)), [])
    }

    func testTheLogStaysUnderOneMegabyte() throws {
        let store = SessionStore(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appendingPathComponent("readings.jsonl")
        try Data(String(repeating: #"{"at":1,"sessionID":"old"}"# + "\n", count: 40_000).utf8).write(to: log)
        store.append(UsageReading(at: 2, sessionID: "new"))
        XCTAssertLessThan(try Data(contentsOf: log).count, SessionStore.logCap)
        XCTAssertEqual(store.readings().last?.sessionID, "new")
        XCTAssertEqual(store.readings().count, try String(contentsOf: log, encoding: .utf8).split(separator: "\n").count)
    }
}
