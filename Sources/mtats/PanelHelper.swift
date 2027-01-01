// SPDX-License-Identifier: MIT
// The panel in a short-lived second copy of the app (ADR-0014). It draws what the app sends: it samples nothing,
// loads no plugin, makes no status item, updater or login item, and writes no preference.
import AppKit
import SwiftUI
import MTatsPluginKit

/// A borderless window that takes keys without making its app the front one.
private final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }

private final class StubWidget: MTatsWidget {
    let id, displayName: String
    let icon: String?
    var cadence: Cadence { .pushed }
    init(_ widget: PanelWidget) { (id, displayName, icon) = (widget.id, widget.name, widget.icon) }
    func sample(_ context: SampleContext) -> Reading? { nil }
}

final class PanelHelper {
    static var isThis: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".panel") == true }

    /// Only for the app around it: started by anything else, it ends at once.
    static func run() -> Never {
        let outer = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var path = [CChar](repeating: 0, count: 4096)
        proc_pidpath(getppid(), &path, 4096)
        guard URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath().path
                == outer.appendingPathComponent("Contents/MacOS/mtats").resolvingSymlinksInPath().path else { exit(1) }
        let helper = PanelHelper()
        helper.listen()
        NSApp.run()
        exit(0)
    }

    private let content = PanelContent()
    private var store: WidgetStore?
    private var domain = ""
    private var reminder: UpdateReminder?
    private var notice: String?
    private var window: NSPanel?
    private var controller: NSHostingController<AnyView>?
    private var sizing: NSKeyValueObservation?
    private var monitors: [Any] = []
    private var opening = 0
    private var shownAt: TimeInterval = 0
    private var idle: Timer?

    private func listen() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in if store == nil { exit(1) } }
        content.shown = { [unowned self] in store?.states ?? [] }
        content.selection.save = { [unowned self] in send(.folded($0)) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [unowned self] note in
            if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier != getpid() { close() }
        }
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            while let line = readLine() { DispatchQueue.main.async { self.take(Data(line.utf8)) } }
            DispatchQueue.main.async { exit(0) } // the app is gone
        }
    }

    private func take(_ line: Data) {
        switch PanelWire.read(line) as ToHelper? {
        case .hello(let domain, let widgets):
            guard let defaults = UserDefaults(suiteName: domain) else { exit(1) }
            let store = WidgetStore(settings: SettingsStore(defaults: defaults))
            widgets.forEach { _ = store.add(StubWidget($0)) }
            (self.domain, self.store) = (domain, store)
        case .facts(let notice, let waiting, let hasUpdates):
            (self.notice, reminder) = (notice, hasUpdates ? UpdateReminder {} : nil)
            reminder?.updateAvailable = waiting
        case .reading(let state): store?.feed(state, fresh: false)
        case .show(let request): show(request)
        case .close: close()
        case nil: break
        }
    }

    private func show(_ request: PanelShow) {
        close()
        idle?.invalidate()
        opening = request.opening
        request.widgets.forEach { store?.feed($0, fresh: true) }
        let selection = content.selection
        (selection.only, selection.folded, selection.link, selection.showsStopped) = (request.widgets.map(\.id), request.folded, nil, true)
        let controller = NSHostingController(rootView: content.view(
            updates: reminder, notice: notice,
            checkForUpdates: { [unowned self] in report(.checkForUpdates, handOver: true) },
            openSettings: { [unowned self] in report(.openSettings) },
            quit: { [unowned self] in report(.quit) },
            // Only a row of another widget can end in a question of the app, which needs the front.
            open: { [unowned self] url, state in report(.open(url: url, widget: state.widget.id), handOver: state.widget.id != "agents") }))
        controller.sizingOptions = [.preferredContentSize]
        let ground = NSVisualEffectView()
        (ground.material, ground.state) = (.popover, .active)
        ground.maskImage = NSImage(size: NSSize(width: 21, height: 21), flipped: false) { NSBezierPath(roundedRect: $0, xRadius: 10, yRadius: 10).fill(); return true }
        ground.maskImage?.capInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        ground.addSubview(controller.view)
        let window = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        (window.level, window.collectionBehavior) = (.popUpMenu, [.canJoinAllSpaces, .fullScreenAuxiliary])
        (window.backgroundColor, window.isOpaque, window.allowsToolTipsWhenApplicationIsInactive) = (.clear, false, true)
        window.contentView = ground
        func fit() {
            let size = controller.view.fittingSize
            controller.view.frame = NSRect(origin: .zero, size: size)
            window.setFrame(NSRect(origin: PanelWire.origin(item: request.item, size: size, screens: NSScreen.screens.map(\.frame)), size: size), display: true)
        }
        fit()
        sizing = controller.observe(\.preferredContentSize) { _, _ in fit() }
        (self.window, self.controller, shownAt) = (window, controller, ProcessInfo.processInfo.systemUptime)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in
                // A key with a modifier is somebody else's shortcut.
                guard event.window === self.window, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return event }
                guard event.keyCode == 53 else { return content.key(event.keyCode) ? nil : event }
                close()
                return nil
            },
            // The press that opened the panel can arrive here late.
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [unowned self] in if $0.timestamp > shownAt { close() } },
        ].compactMap { $0 }
        send(.shown(opening))
    }

    /// A press that ends in a window of the app: only an active app can hand the front on, so the helper takes it for a moment.
    private func report(_ message: ToApp, handOver: Bool = false, tries: Int = 20) {
        if handOver {
            if tries == 20 { NSApp.activate(ignoringOtherApps: true) }
            if !NSApp.isActive, tries > 0 { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.report(message, handOver: true, tries: tries - 1) } }
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: domain)
        }
        send(message)
        close()
    }

    private func close() {
        guard let window else { return }
        monitors.forEach(NSEvent.removeMonitor)
        window.orderOut(nil)
        (self.window, controller, sizing, monitors) = (nil, nil, nil, [])
        send(.closed(opening))
        idle = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { _ in exit(0) }
    }

    private func send(_ message: ToApp) { try? FileHandle.standardOutput.write(contentsOf: PanelWire.line(message)) }
}
