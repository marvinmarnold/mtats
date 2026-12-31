// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// What a press on an item does, apart from AppKit so that a test can hold it. Every item acts at the press, so a
/// panel that the same press has just closed (its own transient behaviour or the click-away monitor can come
/// before the action) closed milliseconds ago, however long the button is held.
enum PanelPress: Equatable {
    case open, close, nothing
    static let samePress: TimeInterval = 0.25
    /// `sameItem`: the item pressed is the one the panel last opened under; another one's press switches to its own.
    static func answer(isOpen: Bool, sameItem: Bool, closedAt: TimeInterval?, now: TimeInterval) -> PanelPress {
        guard sameItem else { return .open }
        if isOpen { return .close }
        return closedAt.map { now - $0 < samePress } ?? false ? .nothing : .open
    }
}

/// What the arrow keys have chosen among the rows that open something.
@Observable final class PanelSelection {
    var link: String?
    /// Return was pressed: the chosen row then acts as if it was clicked.
    var presses = 0
    var showsStopped = false
    var showsQuiet = false
    var showsProjects = false
    /// The sections folded to their heading, by widget id, and where to keep them.
    var folded: Set<String> = []
    /// The widgets of the pressed item, which are all the panel shows.
    @ObservationIgnored var only: Set<String> = []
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

/// The one panel, which every item opens, and everything that closes it. Each opening makes a popover of its own, so
/// that one whose closing animation still runs is never asked to show again, and nothing is kept while it is closed.
final class Panel: NSObject, NSPopoverDelegate {
    private(set) var open: NSPopover?
    /// Held until it has finished closing.
    private var closing: NSPopover?
    private var closedAt: TimeInterval?
    private weak var anchor: NSStatusBarButton?
    private var clickAwayMonitor: Any?
    private var keyMonitor: Any?
    /// A key the panel does not use itself; true when it was taken.
    var onKey: (UInt16) -> Bool = { _ in false }
    var onPress: (NSStatusBarButton) -> Void = { _ in }
    private let content: () -> AnyView
    private let onChange: (Bool) -> Void

    init(content: @escaping () -> AnyView, onChange: @escaping (Bool) -> Void) { (self.content, self.onChange) = (content, onChange) }

    @objc func press(_ button: NSStatusBarButton) {
        switch PanelPress.answer(isOpen: open != nil, sameItem: button === anchor, closedAt: closedAt, now: ProcessInfo.processInfo.systemUptime) {
        case .open:
            close()
            anchor = button
            onPress(button)
            show(below: button)
        case .close: close()
        case .nothing: break
        }
    }

    func close() { open?.close() }

    static func isOwn(_ clicked: NSWindow?, panel: NSWindow?) -> Bool { clicked != nil && clicked === panel }

    private func show(below button: NSView) {
        guard button.window != nil else { return } // `show` throws without one
        onChange(true) // before it is shown, so that it opens at the size of its rows
        let controller = NSHostingController(rootView: content())
        controller.sizingOptions = [.preferredContentSize]
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.delegate = self
        open = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard popover.isShown else { return ended() } // it does nothing for an item that is out of sight
        // An accessory app gets no keys until it is active and the popover is its key window.
        NSApp.activate(ignoringOtherApps: true)
        controller.view.window?.makeKey()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.open?.contentViewController?.view.window else { return event }
            // A key with a modifier is somebody else's shortcut.
            guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return event }
            guard event.keyCode == 53 else { return self.onKey(event.keyCode) ? nil : event }
            self.close()
            // Back to the app that was in front, unless a window of ours is open.
            if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { NSApp.deactivate() }
            return nil
        }
        // `.transient` alone is not enough: for an accessory app, clicks on the desktop or in another app's window
        // don't reliably close the popover.
        clickAwayMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            // While the app is becoming active, macOS can report a click on the panel itself here too. Another app's names no window.
            guard let self, !Self.isOwn(event.window, panel: self.open?.contentViewController?.view.window) else { return }
            self.close()
        }
    }

    private func ended() {
        (open, closing, closedAt) = (nil, open, ProcessInfo.processInfo.systemUptime)
        clickAwayMonitor.map(NSEvent.removeMonitor)
        clickAwayMonitor = nil
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        onChange(false)
    }

    func popoverWillClose(_ notification: Notification) { if notification.object as? NSPopover === open { ended() } }
    func popoverDidClose(_ notification: Notification) { if notification.object as? NSPopover === closing { closing = nil } }
}
