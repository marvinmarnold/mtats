// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

final class HelperUpdateTests: XCTestCase {
    private var root: URL!
    private var app: URL { root.appendingPathComponent("Applications/mtats.app") }
    private var bin: URL { root.appendingPathComponent("Library/Application Support/mtats/bin") }
    private var installed: URL { bin.appendingPathComponent("mtats-agent") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)")
        let helpers = app.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: helpers.appendingPathComponent("mtats-agent"))
    }
    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        try? FileManager.default.removeItem(at: root)
    }

    private func update(applications: [String]? = nil) {
        updateHelper(app: app, home: root.path, applications: applications ?? [app.deletingLastPathComponent().path])
    }
    private func text() -> String? { try? String(contentsOf: installed, encoding: .utf8) }
    private func fileNumber() throws -> Int? { try FileManager.default.attributesOfItem(atPath: installed.path)[.systemFileNumber] as? Int }

    func testOtherBytesAreReplacedByAnExecutable() throws {
        try Data("old".utf8).write(to: installed)
        update()
        XCTAssertEqual(text(), "new")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: installed.path)[.posixPermissions] as? Int, 0o755)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bin.path), ["mtats-agent"])
    }

    func testTheSameBytesAreLeftAlone() throws {
        try Data("new".utf8).write(to: installed)
        let before = try fileNumber()
        update()
        XCTAssertEqual(try fileNumber(), before)
    }

    func testNothingIsMadeWhereNothingIs() {
        update()
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.path))
    }

    func testALinkInPlaceOfTheFileIsLeftAlone() throws {
        let target = root.appendingPathComponent("target")
        try Data("old".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: installed, withDestinationURL: target)
        update()
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: installed.path), target.path)
        XCTAssertEqual(text(), "old")
    }

    func testAnUnwritableFolderKeepsTheOldOne() throws {
        try Data("old".utf8).write(to: installed)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: bin.path)
        update()
        XCTAssertEqual(text(), "old")
    }

    func testAnAppOutsideTheApplicationsFoldersWritesNothing() throws {
        try Data("old".utf8).write(to: installed)
        let outside = root.appendingPathComponent("Downloads/mtats.app")
        try FileManager.default.createDirectory(at: outside.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: app, to: outside)
        updateHelper(app: outside, home: root.path)
        XCTAssertEqual(text(), "old")
        updateHelper(app: app, home: root.path)
        XCTAssertEqual(text(), "new", "the person's own Applications folder counts")
    }
}
