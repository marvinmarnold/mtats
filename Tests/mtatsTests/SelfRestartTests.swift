// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

final class SelfRestartTests: XCTestCase {
    private var file: URL!
    private let samples = ["cpu": [Sample(time: Date(timeIntervalSinceReferenceDate: 5), value: 0.5)]]

    override func setUp() {
        file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    func test_theDecision() {
        func wait(_ idle: TimeInterval, asleep: Bool = false, busy: Bool = false) -> TimeInterval? {
            SelfRestart.wait(idle: idle, quiet: 60, displayAsleep: asleep, busy: busy)
        }
        XCTAssertNil(wait(60))
        XCTAssertEqual(wait(45), 15, "a timer that fired too early waits for what is missing")
        XCTAssertEqual(wait(600, asleep: true), 60)
        XCTAssertEqual(wait(600, busy: true), 60)
    }

    func test_handOver_comesBackOnce_andIsPrivate() throws {
        SelfRestart.hand(samples, to: file)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(SelfRestart.take(file), samples)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(SelfRestart.take(file))
    }

    func test_handOver_isRefused_whenStaleOrGarbageOrReadableByOthers() throws {
        SelfRestart.hand(samples, to: file)
        XCTAssertNil(SelfRestart.take(file, now: Date().addingTimeInterval(61)))
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data("no".utf8), attributes: [.posixPermissions: 0o600]))
        XCTAssertNil(SelfRestart.take(file))
        SelfRestart.hand(samples, to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertNil(SelfRestart.take(file))
    }

    func test_handOver_isNotReadThroughALink() throws {
        let target = file.appendingPathExtension("target")
        defer { try? FileManager.default.removeItem(at: target) }
        SelfRestart.hand(samples, to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertNil(SelfRestart.take(file))
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func test_handshake_saysWhetherTheNewCopyCameUp() {
        func answer(after asks: Int) -> Bool? {
            let heard = expectation(description: "answered")
            var (left, result) = (asks, Bool?.none)
            SelfRestart.await({ left -= 1; return left < 0 }, tries: 3, pause: 0) { result = $0; heard.fulfill() }
            wait(for: [heard], timeout: 1)
            return result
        }
        XCTAssertEqual(answer(after: 2), true)
        XCTAssertEqual(answer(after: 100), false)
    }

    func test_restore_putsTheHandedPointsFirst_andKeepsTheBound() {
        let fixture = StoreFixture(self), widget = CountingWidget("cpu")
        let state = fixture.store.add(widget)
        let many = (0..<History.capacity + 5).map { Sample(time: Date(timeIntervalSinceReferenceDate: Double($0)), value: 2) }
        fixture.store.restore(["cpu": many])
        XCTAssertEqual(state.history.samples.count, History.capacity)
        XCTAssertEqual(state.history.samples.last?.value, 1)
    }
}
