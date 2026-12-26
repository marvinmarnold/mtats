// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import XCTest
@testable import mtats

/// A real click on a real status item: the controller tells the store that its panel opened and that it closed.
/// It shows a popover on screen, so it does nothing unless MTATS_PANEL_CLICKS is set.
final class PanelWiringTests: XCTestCase {
    private func buttons(_ view: NSView) -> [NSStatusBarButton] {
        ((view as? NSStatusBarButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
    }

    private func allButtons() -> [NSStatusBarButton] { NSApp.windows.compactMap(\.contentView).flatMap(buttons) }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func test_clickOpensAndClosesAPanel_andTheStoreIsTold() throws {
        guard ProcessInfo.processInfo.environment["MTATS_PANEL_CLICKS"] != nil else { return }
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        let store = WidgetStore(settings: settings)
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults), store: store)
        let widget = CountingWidget("wiring")
        widget.next = Reading(lines: [Line("1%")], rows: [Row("r", "1")])
        let before = Set(allButtons().map(ObjectIdentifier.init))
        controller.present(widgets: [widget])
        wait(0.5)
        // The widget's own item: new, with its label inside, and not the gear, whose action is the controller's.
        let button = try XCTUnwrap(allButtons().first {
            !before.contains(ObjectIdentifier($0)) && !$0.subviews.isEmpty && $0.target !== controller
        })

        button.performClick(nil)
        wait(1)
        XCTAssertTrue(widget.calls.contains { $0.reason == .panelOpened }, "the store was not told of the opening")
        XCTAssertEqual(store.states[0].rows, [Row("r", "1")])

        button.performClick(nil)
        wait(1.5)
        widget.next = Reading(lines: [Line("2%")], rows: [Row("r", "2")])
        store.tick()
        XCTAssertEqual(store.states[0].label.lines, [Line("2%")], "the clock ran")
        XCTAssertEqual(store.states[0].rows, [Row("r", "1")], "rows were written after the panel closed")
    }
}
