// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

/// All numbers and names here are made up.
final class ReceiptTests: XCTestCase {
    private let payload = Data("""
    {"session_id":"abc-1","transcript_path":"/secret/talk.jsonl","email":"someone@example.com","prompt_id":"p",
     "session_name":"secret plan","workspace":{"current_dir":"/made/up/kite-shop"},"cost":{"total_cost_usd":0.5},
     "context_window":{"total_input_tokens":10,"total_output_tokens":5},
     "rate_limits":{"seven_day":{"used_percentage":41,"resets_at":2000000000}}}
    """.utf8)

    private var store: SessionStore!
    override func setUp() {
        store = SessionStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString)"))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: store.folder) }

    func testOnlyNumbersTheIDAndTheFolderNameAreWritten() throws {
        let file = try XCTUnwrap(StatusLine.parse(payload, key: "7-1", now: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(file.folder, "kite-shop")
        XCTAssertEqual(file.reading.tokens, 15)
        XCTAssertEqual(file.reading.weeklyPercent, 41)
        store.record(file)
        for name in try FileManager.default.contentsOfDirectory(atPath: store.folder.path) {
            let text = try String(contentsOf: store.folder.appendingPathComponent(name), encoding: .utf8)
            for secret in ["secret", "example.com", "talk", "made/up", "made\\/up"] { XCTAssertFalse(text.contains(secret), "\(name): \(secret)") }
        }
    }

    func testARedrawIsNotLoggedAndAnAbsentLimitKeepsTheLast() throws {
        let first = try XCTUnwrap(StatusLine.parse(payload, key: nil, now: Date(timeIntervalSince1970: 100)))
        store.record(first)
        var again = first
        again.reading.at = 130
        store.record(again)
        XCTAssertEqual(store.readings().count, 1)
        var without = again
        (without.reading.weeklyPercent, without.reading.resetsAt, without.reading.costUSD) = (nil, nil, 0.75)
        store.record(without)
        XCTAssertEqual(store.files().first?.reading.weeklyPercent, 41)
        XCTAssertNil(store.readings().last?.weeklyPercent)
    }

    func testABadSessionIDIsRefused() {
        XCTAssertNil(StatusLine.parse(Data(#"{"session_id":"../x"}"#.utf8), key: nil, now: Date()))
        XCTAssertNil(StatusLine.parse(Data("not json".utf8), key: nil, now: Date()))
    }

    func testOneReceiptForEachSessionAndNotKnownIsNeverZero() {
        let load = SessionLoad(key: "7-1", tool: "claude", folder: "kite-shop", startedAt: 0, lastSeen: 150, cpuMs: 61_000,
                               footprint: 0, peakFootprint: 3 << 30, processes: 0, peakProcesses: 4, ended: true)
        let readings = [UsageReading(at: 1, sessionID: "z", key: "9-1", costUSD: 0)]
        let out = ReceiptBuilder.receipts(load: ["7-1": load], files: [], readings: readings, shares: LimitShare.split(readings))
        XCTAssertEqual(out.map(\.key), ["7-1", "9-1"])
        XCTAssertEqual(out[0].text, "kite-shop (claude, ended) | ran 2 min 30 s | CPU 1 min 1 s | peak memory 3.0 GB | processes 4"
            + " | subtasks not known | weekly limit not known")
        XCTAssertNil(out[1].cpuMs)
        XCTAssertTrue(out[1].text.contains("CPU not known"))
    }
}
