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

    /// One popover for every opening. Its close is reported at once, so none of it can reach the next opening.
    func test_everyOpening_isTheSamePopover() throws {
        guard ProcessInfo.processInfo.environment["MTATS_PANEL_CLICKS"] != nil else { return }
        _ = NSApplication.shared
        var changes: [Bool] = []
        let panel = Panel(content: { AnyView(Text("panel").padding()) }, onChange: { changes.append($0) })
        let items = (0..<2).map { _ in NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
        defer { items.forEach(NSStatusBar.system.removeStatusItem) }
        items.forEach { $0.button?.title = "x" }
        wait(0.5)
        let (a, b) = (try XCTUnwrap(items[0].button), try XCTUnwrap(items[1].button))
        panel.press(a)
        let popover = try XCTUnwrap(panel.open)
        XCTAssertTrue(popover.isShown)
        wait(0.6)
        panel.press(a) // the same item closes
        XCTAssertNil(panel.open)
        XCTAssertFalse(popover.isShown, "it still fades")
        XCTAssertNil(popover.contentViewController, "the close was not reported at once")
        wait(0.26) // just past `PanelPress.samePress`
        panel.press(a)
        XCTAssertTrue(panel.open === popover)
        wait(1)
        XCTAssertTrue(popover.isShown, "something of the first opening closed the second")
        XCTAssertNotNil(popover.contentViewController)
        panel.press(b) // the second item while open moves it
        XCTAssertTrue(panel.open === popover)
        wait(1)
        XCTAssertTrue(popover.isShown)
        XCTAssertNotNil(popover.contentViewController)
        panel.close()
        panel.press(a) // closed and opened with nothing between
        wait(1)
        XCTAssertTrue(popover.isShown)
        panel.close()
        XCTAssertEqual(changes, [true, false, true, false, true, false, true, false])
    }

    /// AppKit may ask, for the very press that moved the panel, whether the popover should close.
    func test_thePressThatOpened_doesNotCloseIt() throws {
        guard ProcessInfo.processInfo.environment["MTATS_PANEL_CLICKS"] != nil else { return }
        _ = NSApplication.shared
        let panel = Panel(content: { AnyView(Text("panel").padding()) }, onChange: { _ in })
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        item.button?.title = "x"
        wait(0.5)
        let button = try XCTUnwrap(item.button)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: try XCTUnwrap(button.window).windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        NSApp.postEvent(down, atStart: true)
        XCTAssertNotNil(NSApp.nextEvent(matching: .leftMouseDown, until: Date().addingTimeInterval(1), inMode: .default, dequeue: true))
        panel.press(button)
        let popover = try XCTUnwrap(panel.open)
        XCTAssertFalse(panel.popoverShouldClose(popover))
        XCTAssertTrue(panel.open === popover)
        panel.close()
    }
}
