// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

final class SetupTests: XCTestCase {
    private var folder: URL!
    private var settings: URL { folder.appendingPathComponent("settings.json") }
    private var setup: Setup { Setup(state: folder.appendingPathComponent("state")) }
    private var claude: Setup.Target { Setup.Target(tool: "claude", settings: settings, refresh: 5) }
    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("setup-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ text: String) throws { try Data(text.utf8).write(to: settings) }
    private func json() throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
    }
    private func line() throws -> [String: Any]? { try json()["statusLine"] as? [String: Any] }
    private func backups() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("settings.json.backup-") }.count
    }

    func testItSaysThenSetsThenDoesNothingThenRestores() throws {
        let original = #"{"model":"x","hooks":{"a":[1]},"statusLine":{"type":"command","command":"~/mine.sh","padding":1,"refreshInterval":30}}"#
        try write(original)
        let plan = try setup.install(claude, binary: "/a b/mtats-agent", wrap: false, apply: false)
        XCTAssertTrue(plan.contains("~/mine.sh -> '/a b/mtats-agent' bar"), plan)
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), original)

        _ = try setup.install(claude, binary: "/a b/mtats-agent", wrap: false, apply: true)
        XCTAssertEqual(try line()?["command"] as? String, "'/a b/mtats-agent' bar")
        XCTAssertEqual(try line()?["refreshInterval"] as? Int, 5)
        XCTAssertEqual(try line()?["padding"] as? Int, 1)
        XCTAssertEqual(try json()["model"] as? String, "x")
        XCTAssertNotNil(try json()["hooks"])
        XCTAssertEqual(try backups(), 1)

        XCTAssertTrue(try setup.install(claude, binary: "/a b/mtats-agent", wrap: false, apply: true).contains("nothing to do"))
        XCTAssertEqual(try backups(), 1)

        _ = try setup.undo(claude)
        XCTAssertEqual(try line()?["command"] as? String, "~/mine.sh")
        XCTAssertEqual(try line()?["refreshInterval"] as? Int, 30)
    }

    func testWrapKeepsTheFormerBarAboveOurs() throws {
        try write(#"{"statusLine":{"type":"command","command":"echo it's"}}"#)
        _ = try setup.install(claude, binary: "/m", wrap: true, apply: true)
        _ = try setup.install(claude, binary: "/m", wrap: true, apply: true)
        XCTAssertEqual(try line()?["command"] as? String, #"'/m' bar --wrap 'echo it'\''s'"#)
        _ = try setup.undo(claude)
        XCTAssertEqual(try line()?["command"] as? String, "echo it's")
        XCTAssertNil(try line()?["refreshInterval"])
    }

    func testOurOwnBarWithoutARecordIsNeverWrapped() throws {
        for (found, restored) in [("'/m' bar", nil), (#"'/m' bar --wrap 'echo it'\''s'"#, "echo it's")] as [(String, String?)] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("state"))
            try JSONSerialization.data(withJSONObject: ["statusLine": ["command": found, "refreshInterval": 5]]).write(to: settings)
            _ = try setup.install(claude, binary: "/m", wrap: true, apply: true)
            XCTAssertEqual(try line()?["command"] as? String, found)
            XCTAssertEqual(setup.status(claude), "on")
            _ = try setup.undo(claude)
            XCTAssertEqual(try line()?["command"] as? String, restored)
        }
    }

    func testNoFormerStatusLineAndNoFile() throws {
        let agy = Setup.Target(tool: "antigravity", settings: settings, refresh: nil)
        _ = try setup.install(agy, binary: "/m", wrap: false, apply: true)
        XCTAssertEqual(try line()?["type"] as? String, "command")
        XCTAssertNil(try line()?["refreshInterval"])
        _ = try setup.undo(agy)
        XCTAssertNil(try line())
    }

    func testAFileThatIsNotJSONIsLeftAlone() throws {
        try write("{ // mine")
        XCTAssertThrowsError(try setup.install(claude, binary: "/m", wrap: false, apply: true))
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), "{ // mine")
    }

    func testEveryStatus() throws {
        let gone = Setup.Target(tool: "antigravity", settings: folder.appendingPathComponent("no/settings.json"), refresh: nil)
        XCTAssertEqual(setup.status(gone), "absent")
        XCTAssertEqual(setup.status(claude), "off")
        try write("{ // mine")
        XCTAssertTrue(setup.status(claude).hasPrefix("error "))
        try write("{}")
        _ = try setup.install(claude, binary: "/m", wrap: false, apply: true)
        XCTAssertEqual(setup.status(claude), "on")
        try write(#"{"statusLine":{"command":"other"}}"#)
        XCTAssertEqual(setup.status(claude), "changed")
    }

    func testASaveThatFailsLeavesNoRecord() throws {
        let locked = folder.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let t = Setup.Target(tool: "claude", settings: locked.appendingPathComponent("settings.json"), refresh: 5)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        XCTAssertThrowsError(try setup.install(t, binary: "/m", wrap: false, apply: true))
        XCTAssertEqual(setup.status(t), "off")
    }

    func testARecordThatFailsPutsTheSettingsBack() throws {
        try write("{}")
        try Data().write(to: folder.appendingPathComponent("state"))
        XCTAssertThrowsError(try setup.install(claude, binary: "/m", wrap: false, apply: true))
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), "{}")
    }

    func testAChangeMadeAfterSetupIsNotUndone() throws {
        try write("{}")
        _ = try setup.install(claude, binary: "/m", wrap: false, apply: true)
        try write(#"{"statusLine":{"command":"other"}}"#)
        XCTAssertTrue(try setup.undo(claude).contains("left as it is"))
        XCTAssertEqual(try line()?["command"] as? String, "other")
    }
}
