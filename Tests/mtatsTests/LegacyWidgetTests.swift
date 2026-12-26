// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import SwiftUI
import XCTest
@testable import mtats

/// A widget with a timer and views of its own, counting what is asked of it.
private final class CountingLegacy: LegacyWidget {
    let id = "old", displayName = "Old"
    private(set) var starts: [TimeInterval] = []
    private(set) var stops = 0
    private(set) var samples = 0
    func start(interval: TimeInterval) { starts.append(interval) }
    func stop() { stops += 1 }
    func menuBarView() -> AnyView { AnyView(Text("1%")) }
    func detailView() -> AnyView { AnyView(Text("detail")) }
    func sample(_ context: SampleContext) -> Reading? {
        samples += 1
        return nil
    }
}

final class LegacyWidgetTests: XCTestCase {
    func test_legacyWidget_isStartedAndStoppedAsBefore_andTheClockNeverCallsIt() {
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        let store = WidgetStore(settings: settings)
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults), store: store)
        let old = CountingLegacy(), sampled = CountingWidget("new")
        controller.present(widgets: [old, sampled])
        XCTAssertEqual(old.starts, [1])

        settings.refreshInterval = 2
        controller.applyEnabledState()
        controller.applyEnabledState()
        XCTAssertEqual(old.starts, [1, 2], "restarted for the new speed alone")
        settings.setEnabled(false, widgetID: "old")
        controller.applyEnabledState()
        XCTAssertEqual(old.stops, 1)
        settings.setEnabled(true, widgetID: "old")
        controller.applyEnabledState()
        XCTAssertEqual(old.starts, [1, 2, 2])

        for _ in 0..<100 { store.tick() }
        XCTAssertEqual(sampled.calls.count, 101, "the clock ran")
        XCTAssertEqual(old.samples, 0)
    }
}
