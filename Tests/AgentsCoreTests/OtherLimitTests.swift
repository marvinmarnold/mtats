// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import AgentsWidget
@testable import AgentsCore
@testable import mtats_agent

/// All names and numbers here are made up.
final class OtherLimitTests: XCTestCase {
    private var folder: URL!
    private let now = Date(timeIntervalSince1970: 1_000_000)
    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("other-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func window(_ label: String = "week", _ percent: Any = 59, resets: Any = 1_200_000) -> [String: Any] {
        ["label": label, "percent": percent, "resets": resets]
    }
    private func write(_ tool: String, _ fields: [String: Any] = [:], file: String? = nil) throws {
        var j: [String: Any] = ["tool": tool, "name": tool.capitalized, "at": 999_000, "limits": [window()]]
        j.merge(fields) { _, new in new }
        try JSONSerialization.data(withJSONObject: j).write(to: folder.appendingPathComponent(file ?? tool + ".json"))
    }
    private func rows() -> [Row] {
        var cache = OtherLimit.Cache()
        return OtherLimit.rows(OtherLimit.read(folder: folder, cache: &cache), now: now)
    }
    private func when(_ t: Double) -> String {
        Date(timeIntervalSince1970: t).formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    func testTwoToolsByNameWithBothWindows() throws {
        try write("zed", ["extra": 1])
        try write("glm", ["name": "Acme", "limits": [window(), window("5 hours", 15, resets: 1_007_000)]])
        XCTAssertEqual(rows(), [
            Row("Acme", "59% of the week", fraction: 0.59),
            Row("", "Resets \(when(1_200_000)) · 5 hours 15%, resets \(when(1_007_000))"),
            Row("Zed", "59% of the week", fraction: 0.59), Row("", "Resets \(when(1_200_000))"),
        ])
    }

    func testOldPastItsResetAndUsedUp() throws {
        try write("glm", ["at": 990_000, "limits": [window("week", 59, resets: 999_999), window("5 hours", 15)]])
        let at = Date(timeIntervalSince1970: 990_000).formatted(.dateTime.hour().minute())
        XCTAssertEqual(rows(), [Row("Glm", "15% of the 5 hours", fraction: 0.15), Row("", "Resets \(when(1_200_000)) · as of \(at)")])
        try write("glm", ["limits": [window("week", 140)]])
        XCTAssertEqual(rows(), [Row("Glm", "used up until \(when(1_200_000))", fraction: 1)])
        try write("glm", ["limits": [window(resets: 999_999)]])
        XCTAssertEqual(rows(), [])
    }

    func testEveryBadFieldDropsAndNothingIsGuessed() throws {
        let bad: [[String: Any]] = [["tool": "other"], ["tool": 1], ["name": "a\u{1B}b"], ["name": "a\u{202E}b"], ["name": "a\u{200F}b"],
                                    ["name": String(repeating: "x", count: 41)], ["name": ""], ["at": "1"], ["at": true], ["limits": "none"]]
        for fields in bad {
            try write("glm", fields)
            XCTAssertEqual(rows(), [], "\(fields)")
        }
        let windows: [Any] = [window("a\nb"), window("week", "59"), window("week", true), window(resets: "soon"),
                              ["label": "week", "percent": 1], ["percent": 1, "resets": 1_200_000], 7]
        try write("glm", ["limits": windows + [window("day", -3)]])
        XCTAssertEqual(rows().first, Row("Glm", "0% of the day", fraction: 0))
        XCTAssertEqual(rows().count, 2)
    }

    func testOnlyOrdinarySmallFilesOfAPlainNameAndNotClaude() throws {
        try write("claude")
        try write("glm", file: "GLM.json")
        try write("big", ["pad": String(repeating: "x", count: 17000)])
        try write("real", file: "real.txt")
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("real.json"),
                                                   withDestinationURL: folder.appendingPathComponent("real.txt"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("dir.json"), withIntermediateDirectories: true)
        XCTAssertEqual(rows(), [])
        for i in 0..<10 { try write("t\(i)") }
        XCTAssertEqual(rows().count, 16)
    }

    func testAnUnchangedFileIsNotReadAgain() throws {
        try write("glm")
        var cache = OtherLimit.Cache()
        XCTAssertEqual(OtherLimit.read(folder: folder, cache: &cache).count, 1)
        XCTAssertEqual(cache.opened, 1)
        XCTAssertEqual(OtherLimit.read(folder: folder, cache: &cache).count, 1)
        XCTAssertEqual(cache.opened, 0)
        try write("glm", ["name": "Longer name"])
        XCTAssertEqual(OtherLimit.read(folder: folder, cache: &cache).first?.name, "Longer name")
    }

    func testTheRowsStandAfterClaudesWeekAndChangeNeitherItNorTheBar() throws {
        try write("glm")
        var cache = OtherLimit.Cache()
        let others = OtherLimit.read(folder: folder, cache: &cache)
        let summary = AgentSummary(agents: [AgentEntry(id: "a", name: "tide", state: .working)])
        let week = WeeklyLimit.at(percent: 37, resets: Date(timeIntervalSince1970: 1_100_000))
        let without = AgentsWidget.reading(summary, weekly: week, score: 5, now: now)
        let with = AgentsWidget.reading(summary, weekly: week, score: 5, others: others, now: now)
        XCTAssertEqual(with.lines, without.lines)
        XCTAssertEqual(with.rows, without.rows + OtherLimit.rows(others, now: now))
    }

    func testAntigravitysQuotaIsWrittenWhenItChangesAndNothingElseIsKept() throws {
        func payload(_ left: Double) -> Data {
            Data(#"{"email":"a@example.com","transcript_path":"/x","quota":{"3p-weekly":{"remaining_fraction":0},"gemini-5h":{"remaining_fraction":0.85,"reset_time":"1970-01-12T14:00:00Z"},"gemini-weekly":{"remaining_fraction":\#(left),"reset_time":"1970-01-14T00:00:00.5Z"}}}"#.utf8)
        }
        let file = folder.appendingPathComponent("limits/antigravity.json")
        func record(_ data: Data, _ at: Double) throws -> String {
            recordAgyLimits(data, folder: folder, now: Date(timeIntervalSince1970: at))
            return try String(contentsOf: file, encoding: .utf8)
        }
        let first = try record(payload(0.41), 999_000)
        XCTAssertFalse(first.contains("example") || first.contains("transcript"))
        XCTAssertEqual(try record(payload(0.41), 999_500), first)
        XCTAssertEqual(try record(Data("{}".utf8), 999_600), first)
        XCTAssertNotEqual(try record(payload(0.2), 999_700), first)
        var cache = OtherLimit.Cache()
        XCTAssertEqual(OtherLimit.rows(OtherLimit.read(folder: file.deletingLastPathComponent(), cache: &cache), now: now), [
            Row("Gemini (Antigravity)", "80% of the week", fraction: 0.8),
            Row("", "Resets \(when(1_123_200)) · 5 hours 15%, resets \(when(1_000_800))"),
        ])
        // The same figures half an hour later: still true, and the file says so.
        let second = try record(payload(0.2), 999_800)
        XCTAssertNotEqual(try record(payload(0.2), 1_001_500), second)
        // `true` is no share.
        let third = try record(payload(0.2), 1_001_600)
        let odd = #"{"quota":{"gemini-weekly":{"remaining_fraction":true,"reset_time":"1970-01-14T00:00:00Z"}}}"#
        XCTAssertEqual(try record(Data(odd.utf8), 1_009_000), third)
    }
}
