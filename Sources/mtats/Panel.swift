// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// What a press on an item does, apart from AppKit for a test. Items act at the press, so a panel that the same press closed first (transient behaviour or click-away monitor) closed milliseconds ago, however long it is held.
enum PanelPress: Equatable {
    case open, close, nothing
    static let samePress: TimeInterval = 0.25
    static func answer(isOpen: Bool, closedAt: TimeInterval?, now: TimeInterval, otherItem: Bool = false, pressed: String? = nil, openedAt: String? = nil) -> PanelPress {
        // Another item or label moves the panel there, also when this same press has just closed it.
        if otherItem || (pressed != nil && pressed != openedAt) { return .open }
        if isOpen { return .close }
        return closedAt.map { now - $0 < samePress } ?? false ? .nothing : .open
    }
}

/// What the arrow keys have chosen among the rows that open something.
@Observable final class PanelSelection {
    var link: String?
    /// Return was pressed: the chosen row then acts as if it was clicked.
    var presses = 0
    var showsStopped = true
    /// The sections folded to their heading, by widget id, and where to keep them.
    var folded: Set<String> = []
    /// The widgets the press was on, which are all the panel shows, in its order.
    @ObservationIgnored var only: [String] = []
    @ObservationIgnored var save: (Set<String>) -> Void = { _ in }

    func toggle(_ id: String) {
        folded.formSymmetricDifference([id])
        save(folded)
    }

    /// The link `step` places from the current one, held at both ends; with none chosen, the first or the last.
    static func step(_ links: [String], from current: String?, by step: Int) -> String? {
        guard !links.isEmpty else { return nil }
        guard let at = current.flatMap(links.firstIndex(of:)) else { return step > 0 ? links.first : links.last }
        return links[min(max(at + step, 0), links.count - 1)]
    }
}

/// The one panel, which every item opens, and everything that closes it. It has one popover for its whole life (macOS 26 never frees the glass of one it has shown), which closes without an animation, so that it is never asked to show while it still fades. Its views are dropped while it is closed.
final class Panel: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private var previous: NSRunningApplication?
    private(set) var open: NSPopover?
    private var openedBy: TimeInterval?
    private var closedAt: TimeInterval?
    private weak var anchor: NSStatusBarButton?
    /// The label of the one item for all that was pressed for the latest opening.
    private var openedAt: String?
    /// For keys, and for clicks elsewhere.
    private var monitors: [Any?] = []
    /// A key the panel does not use itself; true when it was taken.
    var onKey: (UInt16) -> Bool = { _ in false }
    var onPress: (NSStatusBarButton, String?) -> Void = { _, _ in }
    var onJump: (URL) -> Void = { _ in }
    private let content: () -> AnyView
    private let onChange: (Bool) -> Void

    init(content: @escaping () -> AnyView, onChange: @escaping (Bool) -> Void) { (self.content, self.onChange) = (content, onChange) }

    @objc func press(_ button: NSStatusBarButton) {
        let bar = button.subviews.lazy.compactMap { $0 as? BarItem }.first
        if let link = bar?.jump { close(); return onJump(link) }
        let pressed = bar?.pressed
        switch PanelPress.answer(isOpen: open != nil, closedAt: closedAt, now: ProcessInfo.processInfo.systemUptime, otherItem: button !== anchor, pressed: pressed, openedAt: openedAt) {
        case .open:
            close()
            openedAt = pressed
            onPress(button, pressed)
            show(below: button)
        case .close: close()
        case .nothing: break
        }
    }

    func close() { open?.close() }

    static func isOwn(_ clicked: NSWindow?, panel: NSWindow?) -> Bool { clicked != nil && clicked === panel }

    private func show(below button: NSStatusBarButton) {
        guard button.window != nil else { return } // `show` throws without one
        onChange(true) // before it is shown, so that it opens at the size of its rows
        let controller = NSHostingController(rootView: content())
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.delegate = self
        (open, anchor, openedBy) = (popover, button, NSApp.currentEvent?.timestamp)
        popover.animates = true // it fades in
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.animates = false // and closes at once, so no close of this opening is reported during the next
        guard popover.isShown else { popover.contentViewController = nil; return ended() } // it does nothing for an item that is out of sight
        // An accessory app gets no keys until it is active and the popover is its key window.
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previous = front }
        NSApp.activate(ignoringOtherApps: true)
        controller.view.window?.makeKey()
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.open?.contentViewController?.view.window else { return event }
            // A key with a modifier is somebody else's shortcut.
            guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return event }
            guard event.keyCode == 53 else { return self.onKey(event.keyCode) ? nil : event }
            self.close()
            return nil
        })
        // `.transient` alone is not enough: for an accessory app, clicks on the desktop or in another app's window don't reliably close the popover.
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            // While the app is becoming active, macOS can report a click on the panel itself here too. Another app's names no window.
            guard let self, !Self.isOwn(event.window, panel: self.open?.contentViewController?.view.window) else { return }
            self.close()
        })
    }

    private func ended() {
        (open, closedAt) = (nil, ProcessInfo.processInfo.systemUptime)
        monitors.compactMap { $0 }.forEach(NSEvent.removeMonitor)
        monitors = []
        onChange(false)
        DispatchQueue.main.async { [weak self] in self?.giveBackKeys() } // after a press on another item has opened it
    }

    /// With nothing of ours left to type into, mtats would stay active and swallow the keys of the app that was in
    /// front: `deactivate()` does not hand them back.
    private func giveBackKeys() {
        guard open == nil, NSApp.isActive, let previous,
              !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
        NSApp.yieldActivation(to: previous)
        previous.activate()
    }

    /// A transient popover keeps a press on its own button from the button's action: it is answered here.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard let button = anchor, let event = NSApp.currentEvent, event.type == .leftMouseDown else { return true }
        if event.timestamp == openedBy { return false } // the press that has just opened it does not close it
        guard event.window === button.window else { return true }
        press(button)
        return false
    }
    func popoverWillClose(_ notification: Notification) { if open != nil { ended() } }
    /// AppKit keeps a closed popover's window: without this its whole view tree stays, about 13 MB of it.
    func popoverDidClose(_ notification: Notification) { if open == nil { popover.contentViewController = nil } }
}
