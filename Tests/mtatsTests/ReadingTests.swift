// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest

/// The value that crosses the seam, and the file format it is also.
final class ReadingTests: XCTestCase {
    func test_reading_goesToJSONAndBack_unchanged() throws {
        let reading = Reading(lines: [Line(" 5%"), Line("1 KB/s", icon: "mtats.up")], severity: .critical,
                              rows: [Row("A", "  5%", fraction: 0.05), Row("", "a note")], load: 0.05)
        XCTAssertEqual(try JSONDecoder().decode(Reading.self, from: JSONEncoder().encode(reading)), reading)
    }

    func test_storedFile_withSchema1_decodesToTheValueExpected() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/reading-schema-1.json")
        let decoded = try JSONDecoder().decode(Reading.self, from: Data(contentsOf: url))
        XCTAssertEqual(decoded, Reading(lines: [Line(" 80%")], severity: .warning,
                                        rows: [Row("Total", "80%"), Row("Core 1", " 80%", fraction: 0.8)]))
    }

    func test_severity_warningAt075_criticalAt09_andNeitherJustBelow() {
        XCTAssertEqual(Severity(fraction: 0.7499), .normal)
        XCTAssertEqual(Severity(fraction: 0.75), .warning)
        XCTAssertEqual(Severity(fraction: 0.8999), .warning)
        XCTAssertEqual(Severity(fraction: 0.9), .critical)
    }
}
