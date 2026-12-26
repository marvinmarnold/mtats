// SPDX-License-Identifier: MIT
import XCTest
import SwiftUI
import MTatsPluginKit
@testable import mtats

private final class StubWidget: LegacyWidget {
    let id: String
    var displayName: String { id }
    init(_ id: String) { self.id = id }
    func start(interval: TimeInterval) {}
    func stop() {}
    func menuBarView() -> AnyView { AnyView(Text("12%").frame(width: 40)) }
    func detailView() -> AnyView { AnyView(Text("detail")) }
}

final class ItemReuseTests: XCTestCase {
    // Removing and recreating status items strands them at the far left (or nowhere) after display
    // changes; switching layouts must only show/hide the items that already exist.
    func test_switchingLayouts_reusesExistingStatusItems() {
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
        controller.present(widgets: [StubWidget("a"), StubWidget("b")])
        let normal = controller.statusItemIdentities

        settings.compactMenuBar = true; controller.applyEnabledState()
        let compact = controller.statusItemIdentities
        XCTAssertTrue(normal.isSubset(of: compact), "no item may be replaced when entering compact")

        settings.compactMenuBar = false; controller.applyEnabledState()
        settings.compactMenuBar = true; controller.applyEnabledState()
        settings.compactMenuBar = false; controller.applyEnabledState()
        XCTAssertEqual(controller.statusItemIdentities, compact, "repeated switching must not create or drop items")
    }

    func test_startingInCompact_neverCreatesSeparateItems() {
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        settings.compactMenuBar = true
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
        controller.present(widgets: [StubWidget("a"), StubWidget("b")])
        // compact item + gear only
        XCTAssertEqual(controller.statusItemIdentities.count, 2)
    }

    // macOS 27 starts the app again when it quits with items on the bar, and removing an item deletes its saved place.
    func test_leavingTheMenuBar_removesEveryItem_andKeepsTheirSavedPlaces() {
        _ = NSApplication.shared
        for compact in [false, true] {
            let defaults = temporaryDefaults()
            let settings = SettingsStore(defaults: defaults)
            settings.compactMenuBar = compact
            let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
            let names = compact ? [StatusItemNames.compact] : [StatusItemNames.widget("quit-a"), StatusItemNames.widget("quit-b")]
            let keys = names.map { "NSStatusItem Preferred Position \($0)" }
            defer { keys.forEach(UserDefaults.standard.removeObject) }
            controller.present(widgets: [StubWidget("quit-a"), StubWidget("quit-b")])
            for (index, key) in keys.enumerated() { UserDefaults.standard.set(400.0 + Double(index), forKey: key) }

            let left = expectation(description: "done is called")
            let start = ProcessInfo.processInfo.systemUptime
            controller.leaveMenuBar {
                XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - start, 0.25)
                left.fulfill()
            }
            XCTAssertTrue(controller.statusItemIdentities.isEmpty)
            // macOS does this to a running app when its items go, though not to a test process.
            keys.forEach(UserDefaults.standard.removeObject)
            controller.leaveMenuBar { XCTFail("a second quit must not start over: the places are deleted by now") }
            settings.compactMenuBar.toggle(); controller.applyEnabledState()
            XCTAssertTrue(controller.statusItemIdentities.isEmpty, "no item may come back")
            wait(for: [left], timeout: 5)
            XCTAssertEqual(keys.map { UserDefaults.standard.double(forKey: $0) }, keys.indices.map { 400.0 + Double($0) })
        }
    }
}
