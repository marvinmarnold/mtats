// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

final class AgentCacheTests: XCTestCase {
    private var folder: URL!
    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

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
        for (name, text) in [("a", #"{"description":"read docs"}"#), ("b", #"{"description":"over","finished":true}"#), ("c", "{"),
                             ("d", #"{"agentType":"worker","description":"tidy up"}"#)] {
            try Data(text.utf8).write(to: folder.appendingPathComponent("agent-\(name).meta.json"))
        }
        XCTAssertEqual(Subtasks.running(in: folder, now: Date()), ["\"read docs\"", "worker \"tidy up\""])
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
