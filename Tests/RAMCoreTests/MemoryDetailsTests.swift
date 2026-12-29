// SPDX-License-Identifier: MIT
import XCTest
@testable import RAMCore

final class MemoryDetailsTests: XCTestCase {
    func test_pressureInWords() {
        XCTAssertEqual(MemoryDetails.words(pressure: .normal), "normal")
        XCTAssertEqual(MemoryDetails.words(pressure: .critical), "critical, the Mac is out of memory")
        XCTAssertEqual(MemoryDetails.words(pressure: nil), "no warning since mtats opened")
    }
}
