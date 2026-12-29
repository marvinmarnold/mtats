// SPDX-License-Identifier: MIT
import XCTest
@testable import RAMCore

final class MemoryDetailsTests: XCTestCase {
    func test_pressureInWords() {
        XCTAssertEqual(MemoryDetails.words(pressure: 1), "normal")
        XCTAssertEqual(MemoryDetails.words(pressure: 4), "critical, the Mac is out of memory")
        XCTAssertEqual(MemoryDetails.words(pressure: nil), "not given by this Mac")
    }
}
