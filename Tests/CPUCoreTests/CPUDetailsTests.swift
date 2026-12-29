// SPDX-License-Identifier: MIT
import XCTest
@testable import CPUCore

final class CPUDetailsTests: XCTestCase {
    func test_thermalStateInWords() {
        XCTAssertEqual(CPUDetails.words(.nominal), "normal")
        XCTAssertEqual(CPUDetails.words(.serious), "high, the Mac is slowing down")
    }

    func test_uptimeInWords() {
        XCTAssertEqual(CPUDetails.uptimeWords(90), "1 min")
        XCTAssertEqual(CPUDetails.uptimeWords(-300), "0 min") // the clock was set back
        XCTAssertEqual(CPUDetails.uptimeWords(3 * 86_400 + 4 * 3600), "3 d 4 h")
    }
}
