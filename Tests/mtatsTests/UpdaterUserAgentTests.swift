// SPDX-License-Identifier: MIT
import Sparkle
import XCTest

// An update check is told apart from other requests by its user agent, which ends in the updater's version.
final class UpdaterUserAgentTests: XCTestCase {
    func test_defaultUserAgentEndsInTheFrameworksOwnVersion() throws {
        let version = try XCTUnwrap(
            Bundle(for: SPUUpdater.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        // Never started: no request is made and no window opens.
        let driver = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        XCTAssertTrue(updater.userAgentString.hasSuffix(" Sparkle/\(version)"), updater.userAgentString)
    }
}
