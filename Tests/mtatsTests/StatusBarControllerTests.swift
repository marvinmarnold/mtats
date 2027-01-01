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
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(window?.firstResponder === window, "no focus ring before a key is pressed")
        window?.close()
    }

    func test_theSettingsWindow_isAsHighAsItsRows() throws {
        _ = NSApplication.shared
        let defaults = temporaryDefaults(), settings = SettingsStore(defaults: defaults), store = WidgetStore(settings: settings)
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults), store: store)
        for id in ["a", "b", "c"] { _ = store.add(CountingWidget(id)) }
        controller.openSettings()
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "mtats Settings" && $0.isVisible })
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        func height() -> CGFloat { window.contentRect(forFrameRect: window.frame).height }
        XCTAssertGreaterThan(content.fittingSize.height, 280) // the height it is made with
        XCTAssertEqual(height(), content.fittingSize.height, accuracy: 1)
        let (top, before) = (window.frame.maxY, height())
        _ = store.add(CountingWidget("late"))
        settings.objectWillChange.send()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertGreaterThan(height(), before, "a row was added")
        XCTAssertEqual(height(), content.fittingSize.height, accuracy: 1)
        XCTAssertEqual(window.frame.maxY, top, accuracy: 1)
    }
}
