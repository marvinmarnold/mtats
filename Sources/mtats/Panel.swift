// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// What a press on an item does, apart from AppKit so that a test can hold it. Every item acts at the press, so a
/// panel that the same press has just closed (its own transient behaviour or the click-away monitor can come
/// before the action) closed milliseconds ago, however long the button is held.
enum PanelPress: Equatable {
    case open, close, nothing
    static let samePress: TimeInterval = 0.25
    static func answer(isOpen: Bool, closedAt: TimeInterval?, now: TimeInterval) -> PanelPress {
        if isOpen { return .close }
        return closedAt.map { now - $0 < samePress } ?? false ? .nothing : .open
    }
}

/// The one panel, which every item opens, and everything that closes it. Each opening makes a popover of its own, so
/// that one whose closing animation still runs is never asked to show again, and nothing is kept while it is closed.
final class Panel: NSObject, NSPopoverDelegate {
    private(set) var open: NSPopover?
    /// Held until it has finished closing.
    private var closing: NSPopover?
    private var closedAt: TimeInterval?
    private var clickAwayMonitor: Any?
    private let content: () -> AnyView
    private let onChange: (Bool) -> Void

    init(content: @escaping () -> AnyView, onChange: @escaping (Bool) -> Void) { (self.content, self.onChange) = (content, onChange) }

    @objc func press(_ button: NSStatusBarButton) {
        switch PanelPress.answer(isOpen: open != nil, closedAt: closedAt, now: ProcessInfo.processInfo.systemUptime) {
        case .open: show(below: button)
        case .close: close()
        case .nothing: break
        }
    }

    func close() { open?.close() }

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
        // `.transient` alone is not enough: for an accessory app, clicks on the desktop or in another app's window
        // don't reliably close the popover.
        clickAwayMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in self?.close() }
    }

    private func ended() {
        (open, closing, closedAt) = (nil, open, ProcessInfo.processInfo.systemUptime)
        clickAwayMonitor.map(NSEvent.removeMonitor)
        clickAwayMonitor = nil
        onChange(false)
    }

    func popoverWillClose(_ notification: Notification) { if notification.object as? NSPopover === open { ended() } }
    func popoverDidClose(_ notification: Notification) { if notification.object as? NSPopover === closing { closing = nil } }
}
