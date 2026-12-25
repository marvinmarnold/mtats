// SPDX-License-Identifier: MIT
import XCTest

extension XCTestCase {
    /// Preferences for one test, gone when it ends. The suite is a path in a folder of its own: a suite with
    /// a plain name leaves a file in ~/Library/Preferences, which the system writes again after it is removed.
    func temporaryDefaults() -> UserDefaults {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mtats.tests.\(UUID())")
        XCTAssertNoThrow(try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true))
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return UserDefaults(suiteName: folder.appendingPathComponent("defaults").path)!
    }
}
