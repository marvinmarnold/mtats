// SPDX-License-Identifier: MIT
import XCTest
@testable import NetworkCore

final class PublicIPFetcherTests: XCTestCase {
    func test_parsesPlainTextIPResponse() {
        XCTAssertEqual(PublicIP.parse("203.0.113.42\n"), "203.0.113.42")
    }

    func test_rejectsGarbageResponse() {
        // Review Focus: a captive portal or proxy can return an HTML error page instead of
        // an IP. Must return nil, not a garbage "IP".
        XCTAssertNil(PublicIP.parse("<html>captive portal</html>"))
        XCTAssertNil(PublicIP.parse("192.0.2.x"))
        XCTAssertNil(PublicIP.parse("192.0.2"))
    }

    func test_rejectsEmptyResponse() {
        XCTAssertNil(PublicIP.parse(""))
    }
}
