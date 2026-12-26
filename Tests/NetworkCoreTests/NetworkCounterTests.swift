// SPDX-License-Identifier: MIT
import XCTest
@testable import NetworkCore

/// `Tests/Fixtures/ifmib-before.hex` and `ifmib-after.hex` hold one `struct ifmibdata` a line, as
/// `IFMIB_IFDATA` answered on a Mac for `lo0` and `en0`, two seconds apart in the story. Kept from the recording:
/// each name, the flags, and the data's kind, header length and MTU. The byte counts are set by hand, so that
/// `en0` receives across the 4 GiB line, and every other byte is zero. The record holds no address.
final class NetworkCounterTests: XCTestCase {
    private func records(_ name: String) throws -> [[UInt8]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name).hex")
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { line in
            let digits = Array(line)
            return try stride(from: 0, to: digits.count, by: 2).map { try XCTUnwrap(UInt8(String(digits[$0...$0 + 1]), radix: 16)) }
        }
    }

    func test_counterCrossing4GiB_fromARecordedBuffer_givesTheTrueRate() throws {
        let before = Interfaces.counters(in: try records("ifmib-before"))
        let after = Interfaces.counters(in: try records("ifmib-after"))
        XCTAssertEqual(after["en0"]?.received, 4_294_968_320)
        let rates = Interfaces.rates(previous: before, current: after, seconds: 2)
        XCTAssertEqual(rates["en0"]?.down, 1024)
        XCTAssertEqual(rates["en0"]?.up, 2048)
    }

    func test_recordedBuffer_leavesOutLoopback() throws {
        let recorded = try records("ifmib-before")
        XCTAssertEqual(recorded.count, 2)
        XCTAssertEqual(Array(Interfaces.counters(in: recorded).keys), ["en0"])
    }

    func test_shortRecord_isSkipped() throws {
        let recorded = try records("ifmib-before")
        XCTAssertEqual(Interfaces.counters(in: recorded.map { Array($0.dropLast()) }).count, 0)
    }

    /// One that goes away between two samples takes nothing from the others' total.
    func test_interfaceDisappearsBetweenSamples_isIgnoredNotCrashing() {
        let rates = Interfaces.rates(previous: ["en0": (100, 100), "utun0": (100, 100)], current: ["en0": (200, 300)], seconds: 1)
        XCTAssertEqual(Array(rates.keys), ["en0"])
        XCTAssertEqual(rates["en0"]?.down, 100)
        XCTAssertEqual(rates["en0"]?.up, 200)
    }

    func test_interfaceCounterReset_isSkippedNotNegative() {
        let rates = Interfaces.rates(previous: ["en0": (50_000, 10_000)], current: ["en0": (200, 100)], seconds: 1)
        XCTAssertEqual(rates["en0"]?.down, 0)
        XCTAssertEqual(rates["en0"]?.up, 0)
    }

    func test_zeroElapsed_doesNotDivideByZero() {
        XCTAssertTrue(Interfaces.rates(previous: ["en0": (100, 100)], current: ["en0": (200, 200)], seconds: 0).isEmpty)
    }
}
