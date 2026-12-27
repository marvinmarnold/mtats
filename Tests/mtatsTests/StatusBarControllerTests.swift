// SPDX-License-Identifier: MIT
import SwiftUI
import XCTest
@testable import mtats

final class StatusBarControllerTests: XCTestCase {
    // Every item delivers its press with `button.target = panel; button.action = #selector(Panel.press(_:))`.
    // AppKit can only dispatch that to an NSObject that responds to the selector; a plain Swift class
    // receives nothing and the press silently does nothing.
    func test_thePanel_respondsToPress() {
        let panel: AnyObject = Panel(content: { AnyView(EmptyView()) }, onChange: { _ in })
        XCTAssertTrue(panel is NSObject, "status-item action targets must be NSObject subclasses")
        XCTAssertTrue(panel.responds(to: NSSelectorFromString("press:")))
    }

    func test_openSettings_createsTheSettingsWindow() {
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let controller = StatusBarController(settings: SettingsStore(defaults: defaults), loader: PluginLoader(defaults: defaults))
        controller.openSettings()
        let window = NSApp.windows.first { $0.title == "mtats Settings" }
        XCTAssertNotNil(window)
        window?.close()
    }
}
