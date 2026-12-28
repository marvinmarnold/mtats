// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import SwiftUI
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
        // The widget's own item: new, with its label inside.
        let button = try XCTUnwrap(allButtons().first { !before.contains(ObjectIdentifier($0)) && !$0.subviews.isEmpty })

        button.performClick(nil)
        wait(1)
        XCTAssertTrue(widget.calls.contains { $0.reason == .panelOpened }, "the store was not told of the opening")
        XCTAssertEqual(store.states[0].rows, [Row("r", "1")])

        button.performClick(nil)
        wait(1.5)
        XCTAssertNil((button.target as? Panel)?.open, "the second click left the panel open")
        widget.next = Reading(lines: [Line("2%")], rows: [Row("r", "2")])
        store.tick()
        XCTAssertEqual(store.states[0].label.lines, [Line("2%")], "the clock ran")
        XCTAssertEqual(store.states[0].rows, [Row("r", "1")], "rows were written after the panel closed")
    }

    /// A press while the old popover still fades opens a new one.
    func test_aSecondOpening_isANewPopover() throws {
        guard ProcessInfo.processInfo.environment["MTATS_PANEL_CLICKS"] != nil else { return }
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "nothing fades with Reduce Motion on")
        _ = NSApplication.shared
        var changes: [Bool] = []
        let panel = Panel(content: { AnyView(Text("panel").padding()) }, onChange: { changes.append($0) })
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        item.button?.title = "x"
        wait(0.5)
        let button = try XCTUnwrap(item.button)
        panel.press(button)
        let first = try XCTUnwrap(panel.open)
        XCTAssertTrue(first.isShown)
        wait(0.5)
        panel.press(button)
        XCTAssertNil(panel.open)
        wait(0.26) // just past `PanelPress.samePress`, inside the closing animation
        // macOS now and then drops a fade (13 ms measured, about 0.53 s as a rule): then nothing was tried.
        try XCTSkipIf(!first.isShown, "the first popover was already gone at the second press")
        panel.press(button)
        let second = try XCTUnwrap(panel.open)
        XCTAssertFalse(first === second)
        XCTAssertTrue(second.isShown)
        wait(1)
        panel.close()
        wait(1)
        XCTAssertEqual(changes, [true, false, true, false])
    }
}
