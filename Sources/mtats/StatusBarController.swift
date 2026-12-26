// Sources/mtats/StatusBarController.swift
// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import MTatsPluginKit

/// An NSObject because the ⚙ status item sends its click to `self` via target/action; AppKit can
/// only dispatch that to an NSObject that responds to the selector. As a plain Swift class the
/// click was silently dropped and Settings never opened.
public final class StatusBarController: NSObject {
    /// One per widget; lives in its own status item, or inside `combinedItem` in combined mode.
    private final class Slot {
        let widget: MTatsWidget
        let hosting: PassthroughHostingView<AnyView>
        let popover = NSPopover()
        var item: NSStatusItem?
        /// Grow-only content width, so a value changing digit count doesn't shift items to its left.
        var contentWidth: CGFloat = 0
        init(widget: MTatsWidget, hosting: PassthroughHostingView<AnyView>) { self.widget = widget; self.hosting = hosting }
    }
    private var slots: [String: Slot] = [:]
    private var slotOrder: [String] = []
    private var widgets: [MTatsWidget] = []
    private var combinedItem: NSStatusItem?
    private var gearHosting: PassthroughHostingView<AnyView>?
    /// Set when macOS hid one of our items; cleared when the display configuration changes.
    private var autoCombined = false
    private var isCombined = false
    private var hiddenDebounce = HiddenDebounce()
    private var visibilityTimer: Timer?
    private var screensAsleep = false
    private var displaySettle = DisplaySettle()
    private var revertWork: DispatchWorkItem?
    /// Interval each widget was last started at; absent means stopped.
    private var runningIntervals: [String: TimeInterval] = [:]
    private var settingsItem: NSStatusItem?
    /// The app is quitting: the items are gone and none may come back.
    private var isLeaving = false
    private var settingsWindow: NSWindow?
    private let settings: SettingsStore
    private let loader: PluginLoader
    private let updateControls: UpdateControls?
    private let store: WidgetStore

    init(settings: SettingsStore, loader: PluginLoader, updateControls: UpdateControls? = nil, store: WidgetStore? = nil) {
        self.settings = settings
        self.store = store ?? WidgetStore(settings: settings)
        self.loader = loader
        self.updateControls = updateControls
        super.init()
    }

    /// Gives each widget not presented yet its status item. A further call with an
    /// expanded widget list leaves the existing items for widgets already presented
    /// alone; only genuinely new widgets get a new item.
    public func present(widgets: [MTatsWidget]) {
        let alreadyPresentedIDs = Set(self.widgets.map(\.id))
        let newWidgets = widgets.filter { !alreadyPresentedIDs.contains($0.id) }
        guard !newWidgets.isEmpty else { return }
        self.widgets.append(contentsOf: newWidgets)
        // Decide the layout before creating anything, so no item is made only to be hidden.
        if settings.compactMenuBar, !isCombined { setCombined(true) }

        for widget in newWidgets {
            // Sized from the rendered content, not per-widget constants: the Host has no
            // built-in knowledge of specific widgets (spec §4.1), and third-party widgets
            // need room too. NSStatusItem.squareLength/.variableLength are sentinels (-2/-1),
            // never usable as view dimensions.
            // A widget with views of its own brings them; for any other the host draws what the store holds.
            let state = store.add(widget), legacy = widget as? LegacyWidget
            let hosting = PassthroughHostingView(rootView: legacy?.menuBarView() ?? AnyView(Observed {
                WidgetLabel(icon: widget.icon, lines: state.label.lines, severity: state.label.severity)
            }))
            let slot = Slot(widget: widget, hosting: hosting)
            hosting.onLayout = { [weak self, weak slot, weak hosting] in
                guard let self, let slot, let hosting else { return }
                let grown = max(slot.contentWidth, hosting.fittingSize.width.rounded(.up))
                if grown != slot.contentWidth {
                    slot.contentWidth = grown
                    self.relayout()
                }
            }

            // Every dropdown carries a Settings button: if macOS hides the ⚙ item, any visible indicator
            // is still a way in.
            let title = legacy == nil ? (name: widget.displayName, icon: widget.icon) : nil
            let detail = NSHostingController(rootView: PanelFrame(title: title, updates: updateControls, openSettings: { [weak self] in self?.showSettings() }) {
                if let legacy { legacy.detailView() } else { Observed { PanelRows(rows: state.rows) } }
            })
            // Let the popover take the detail view's size, so content isn't clipped and the
            // arrow sits over the status item instead of drifting to a fixed default size.
            detail.sizingOptions = [.preferredContentSize]
            slot.popover.contentViewController = detail
            slot.popover.behavior = .transient
            PopoverShower.shared.track(slot.popover) { [weak store] in store?.panel(widget.id, isOpen: $0) }

            slots[widget.id] = slot
            slotOrder.append(widget.id)
            slot.contentWidth = hosting.fittingSize.width.rounded(.up)
            attach(slot)
            // Apply the public-IP toggle before start() — start() can fire an immediate
            // lookup, and doing that before the toggle is applied would ignore a user who
            // has it turned off (a privacy-relevant external call per spec §6).
            if let toggleable = widget as? PublicIPToggleable {
                toggleable.setPublicIPLookupEnabled(settings.publicIPLookupEnabled)
            }
            apply(to: widget)
        }

        if settingsItem == nil { presentSettingsMenuItem(); startVisibilityMonitor() }
        refreshLayout()
    }

    /// spec §6: disabling a Widget must make it disappear from the menu bar, not just stop
    /// updating. Only widgets whose enabled state or the refresh interval actually changed are
    /// touched — restarting everything on any toggle wipes sampling baselines and makes the
    /// Network widget re-hit the public-IP service.
    public func applyEnabledState() {
        for widget in widgets {
            if let toggleable = widget as? PublicIPToggleable {
                toggleable.setPublicIPLookupEnabled(settings.publicIPLookupEnabled)
            }
            apply(to: widget)
        }
        store.settingsChanged()
        refreshLayout()
    }

    private func apply(to widget: MTatsWidget) {
        guard let widget = widget as? LegacyWidget else { return }
        let enabled = settings.isEnabled(widgetID: widget.id)
        switch WidgetLifecycle.action(runningInterval: runningIntervals[widget.id], enabled: enabled, interval: settings.refreshInterval) {
        case .start(let interval):
            widget.start(interval: interval)
            runningIntervals[widget.id] = interval
        case .stop:
            widget.stop()
            runningIntervals[widget.id] = nil
        case .none:
            break
        }
    }

    private func makeSettingsView() -> SettingsView {
        SettingsView(settings: settings, widgets: widgets, loader: loader, updateControls: updateControls, onToggle: { [weak self] in self?.applyEnabledState() })
    }

    /// Every status item this controller has created, for tests asserting items are reused.
    var statusItemIdentities: Set<ObjectIdentifier> {
        var all = Set(slots.values.compactMap { $0.item }.map { ObjectIdentifier($0) })
        if let combinedItem { all.insert(ObjectIdentifier(combinedItem)) }
        if let settingsItem { all.insert(ObjectIdentifier(settingsItem)) }
        return all
    }

    // MARK: - Layout (separate items vs one combined item)

    private func enabledSlots() -> [Slot] {
        slotOrder.compactMap { slots[$0] }.filter { settings.isEnabled(widgetID: $0.widget.id) }
    }

    /// Decides the mode, then lays everything out. Cheap; called on any change.
    private func refreshLayout() {
        guard !isLeaving else { return }
        let want = settings.compactMenuBar || autoCombined
        if want != isCombined { setCombined(want) } else { relayout() }
    }

    private func setCombined(_ combined: Bool) {
        PopoverShower.shared.closeAll()
        isCombined = combined
        if combined, combinedItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = StatusItemNames.compact
            item.button?.target = self
            item.button?.action = #selector(combinedClicked(_:))
            combinedItem = item
        }
        if combined, gearHosting == nil {
            let gear = PassthroughHostingView(rootView: AnyView(Text("⚙")))
            gearHosting = gear
        }
        for id in slotOrder { if let slot = slots[id] { attach(slot) } }
        if let gear = gearHosting {
            gear.removeFromSuperview()
            if combined { combinedItem?.button?.addSubview(gear) }
        }
        relayout()
    }

    /// Puts a slot's view in the right status item for the current mode. Items are created once and
    /// only shown or hidden afterwards: removing and recreating status items is what loses their
    /// saved position and can leave macOS holding stale state for the app.
    private func attach(_ slot: Slot) {
        slot.hosting.removeFromSuperview()
        if isCombined {
            combinedItem?.button?.addSubview(slot.hosting)
        } else {
            let item = slot.item ?? makeWidgetItem(for: slot)
            item.button?.addSubview(slot.hosting)
        }
    }

    private func makeWidgetItem(for slot: Slot) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = StatusItemNames.widget(slot.widget.id)
        item.button?.target = PopoverShower.shared
        item.button?.action = #selector(PopoverShower.toggle(_:))
        if let button = item.button { PopoverShower.shared.register(button: button, popover: slot.popover, anchor: slot.hosting) }
        slot.item = item
        return item
    }

    private func relayout() {
        let enabled = enabledSlots()
        for slot in slots.values { slot.hosting.isHidden = !enabled.contains { $0 === slot } }
        let height = NSStatusBar.system.thickness
        if isCombined {
            settingsItem?.isVisible = false
            for slot in slots.values { slot.item?.isVisible = false }
            combinedItem?.isVisible = true
            var widths = enabled.map(\.contentWidth)
            let gearWidth = gearHosting.map { $0.fittingSize.width.rounded(.up) } ?? 0
            widths.append(gearWidth)
            let layout = MenuBarFit.layout(widths: widths)
            for (slot, x) in zip(enabled, layout.offsets) {
                let frame = NSRect(x: x, y: 0, width: slot.contentWidth, height: height)
                if slot.hosting.frame != frame { slot.hosting.frame = frame }
            }
            if let gear = gearHosting, let x = layout.offsets.last {
                let frame = NSRect(x: x, y: 0, width: gearWidth, height: height)
                if gear.frame != frame { gear.frame = frame }
            }
            if combinedItem?.length != layout.total { combinedItem?.length = layout.total }
        } else {
            combinedItem?.isVisible = false
            settingsItem?.isVisible = true
            for slot in slots.values {
                let enabled = settings.isEnabled(widgetID: slot.widget.id)
                slot.item?.isVisible = enabled
                let width = slot.contentWidth + WidgetLifecycle.itemPadding
                if slot.item?.length != width { slot.item?.length = width }
                let frame = NSRect(x: WidgetLifecycle.itemPadding / 2, y: 0, width: slot.contentWidth, height: height)
                if slot.hosting.frame != frame { slot.hosting.frame = frame }
            }
        }
    }

    /// Click on the combined item: open what is under the pointer (on macOS 27 the event seems to give the button's centre).
    /// The event's place counts only when the pointer is not over the item on the item's display: moved on, or another display.
    @objc private func combinedClicked(_ sender: NSStatusBarButton) {
        let pointer = NSEvent.mouseLocation
        let over = sender.window.flatMap { PanelClicks.isOver($0.frame, display: $0.screen?.frame, pointer: pointer) ? $0.convertPoint(fromScreen: pointer) : nil }
        guard let point = over ?? NSApp.currentEvent?.locationInWindow else { return }
        let enabled = enabledSlots()
        let hit = PanelClicks.slot(at: sender.convert(point, from: nil).x, slots: enabled.map(\.hosting.frame), gear: gearHosting?.frame)
        if hit == .settings { openSettings() }
        if case .indicator(let i) = hit { PopoverShower.shared.toggle(popover: enabled[i].popover, relativeTo: enabled[i].hosting) }
    }

    /// Takes the items off the bar and calls `done` 0.3 s later. macOS 27 often starts an app again when it quits with
    /// items on the bar, or right after they went. Removing an item also deletes the place a person gave it, so that is put back.
    func leaveMenuBar(then done: @escaping () -> Void) {
        guard !isLeaving else { return } // a second quit: the first one's `done` ends the app
        isLeaving = true
        let defaults = UserDefaults.standard
        let places = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("NSStatusItem ") }
        PopoverShower.shared.closeAll()
        for item in slots.values.map(\.item) + [combinedItem, settingsItem] { item.map(NSStatusBar.system.removeStatusItem) }
        slots.values.forEach { $0.item = nil }
        (combinedItem, settingsItem) = (nil, nil)
        let timer = Timer(timeInterval: 0.3, repeats: false) { _ in
            places.forEach { defaults.set($0.value, forKey: $0.key) }
            done()
        }
        RunLoop.main.add(timer, forMode: .common) // AppKit waits for the reply in a mode of its own
    }

    // MARK: - Noticing that macOS hid us

    private func startVisibilityMonitor() {
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.checkVisibility() }
        RunLoop.main.add(timer, forMode: .common)
        visibilityTimer = timer
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displaysChanged()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.screensAsleep = true }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensAsleep = false
            self?.displaysChanged()
        }
    }

    /// A monitor was plugged in/removed or a display woke. macOS reshuffles item windows for a few
    /// seconds, so wait for quiet, then start over with the normal layout and judge it again.
    private func displaysChanged() {
        displaySettle.noteChange()
        hiddenDebounce.reset()
        revertWork?.cancel()
        guard autoCombined else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.displaySettle.isSettled() else { return }
            self.autoCombined = false
            self.refreshLayout()
        }
        revertWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + displaySettle.quietPeriod + 0.5, execute: work)
    }

    private func visibleItemIsHidden(_ item: NSStatusItem?) -> Bool? {
        guard let item, item.isVisible, let window = item.button?.window else { return item?.isVisible == true ? true : nil }
        guard let screen = window.screen ?? NSScreen.main else { return true }
        // No menu bar on this screen right now (full-screen app, auto-hide): nothing to judge.
        guard screen.frame.maxY - screen.visibleFrame.maxY >= 1 else { return nil }
        let usable = MenuBarFit.usableArea(screenFrame: screen.frame, rightOfNotch: screen.auxiliaryTopRightArea)
        return MenuBarFit.isHidden(itemFrame: window.frame, hasScreen: window.screen != nil, usable: usable)
    }

    /// True when no external monitor is attached (CGDisplayIsBuiltin per screen).
    private func autoCollapseAllowed() -> Bool {
        let flags = NSScreen.screens.compactMap { screen -> Bool? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
        }
        return MenuBarFit.autoCollapseAllowed(displayIsBuiltIn: flags)
    }

    private func checkVisibility() {
        guard autoCollapseAllowed() else { return }
        guard !screensAsleep, displaySettle.isSettled(), !autoCombined, !settings.compactMenuBar else { return }
        let candidates = slotOrder.compactMap { slots[$0]?.item } + [settingsItem]
        let verdicts = candidates.compactMap(visibleItemIsHidden)
        guard !verdicts.isEmpty else { return }
        if hiddenDebounce.record(hidden: verdicts.contains(true)) {
            autoCombined = true
            refreshLayout()
        }
    }

    /// spec §6 requires Settings to actually be reachable. A small "⚙" status item is the
    /// simplest way to do that for v1 — no Dock icon (LSUIElement), so there's no menu bar
    /// "app menu" to hang a Settings item off of otherwise.
    private func presentSettingsMenuItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = StatusItemNames.settings
        item.button?.title = "⚙"
        item.button?.target = self
        item.button?.action = #selector(openSettings)
        settingsItem = item
    }

    /// Also reached by launching the app again (Spotlight/Finder) while it is already running.
    public func showSettings() { openSettings() }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 280), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "mtats Settings"
            window.contentView = NSHostingView(rootView: makeSettingsView())
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }
        // An LSUIElement app is never frontmost, and a plain `activate()` is cooperative: it doesn't
        // take focus from the app you're in, so the window opened *behind* Chrome and looked like
        // the click did nothing (verified with a window-order probe). Bring it forward explicitly.
        if let window = settingsWindow {
            let anchorWindow = (isCombined ? combinedItem : settingsItem)?.button?.window
            if let anchor = anchorWindow?.frame, let visible = (anchorWindow?.screen ?? NSScreen.main)?.visibleFrame {
                window.setFrameOrigin(SettingsPlacement.origin(size: window.frame.size, below: anchor, in: visible))
            } else {
                window.center()
            }
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// NSView's default hit-testing claims any click inside its bounds, including a plain
/// non-interactive SwiftUI Text — which would swallow clicks meant for the NSStatusBarButton
/// hosting it (the popover toggle would never fire). Returning nil lets the click pass through.
/// Also reports each layout pass so the status item can grow when the SwiftUI content gets
/// wider. (Overriding invalidateIntrinsicContentSize doesn't work for this: NSHostingView
/// doesn't route content-size changes through it — verified with a status-item probe.)
private final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    var onLayout: (() -> Void)?
    private var isReporting = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        // Resizing inside the callback triggers another layout pass; don't recurse.
        guard !isReporting else { return }
        isReporting = true
        onLayout?()
        isReporting = false
    }
}

/// Draws again when something that `content` reads from the store has changed.
private struct Observed<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// What a click does, apart from AppKit so that tests can hold it. Interim: removed in 0.3.0.
enum PanelClicks {
    static let reopenGuard: TimeInterval = 0.5
    /// No for the click whose own press has just closed this panel: showing it again would undo that.
    static func mayShow(_ panel: ObjectIdentifier, lastClosed: (panel: ObjectIdentifier, at: TimeInterval)?, now: TimeInterval) -> Bool {
        lastClosed.map { $0.panel != panel || now - $0.at >= reopenGuard } ?? true
    }
    /// Whether the pointer is over the item on the display that holds the item's window. The top edge of the screen counts.
    static func isOver(_ window: CGRect, display: CGRect?, pointer: CGPoint) -> Bool {
        (window.minX...window.maxX).contains(pointer.x) && display.map { NSMouseInRect(pointer, $0, false) } ?? false
    }
    enum Hit: Equatable { case settings, indicator(Int) }
    static func slot(at x: CGFloat, slots: [CGRect], gear: CGRect?) -> Hit? {
        if let gear, gear.contains(CGPoint(x: x, y: gear.midY)) { return .settings }
        let hit = slots.firstIndex { $0.insetBy(dx: -MenuBarFit.slotGap / 2, dy: 0).contains(CGPoint(x: x, y: $0.midY)) }
        return (hit ?? slots.indices.last).map(Hit.indicator)
    }
}

/// Shared target/action so each status item's button can toggle its own popover, and so a click
/// anywhere else on screen dismisses it. `.transient` alone doesn't: for an accessory (no Dock icon)
/// app, clicks on the desktop or in another app's window don't reliably close the popover.
private final class PopoverShower: NSObject, NSPopoverDelegate {
    static let shared = PopoverShower()
    private var tracked: [NSPopover] = []
    private var byButton: [ObjectIdentifier: (popover: NSPopover, anchor: NSView)] = [:]
    private var clickAwayMonitor: Any?
    private var lastClosed: (panel: ObjectIdentifier, at: TimeInterval)?
    private var onShown: [ObjectIdentifier: (Bool) -> Void] = [:]

    func track(_ popover: NSPopover, shown: @escaping (Bool) -> Void) {
        onShown[ObjectIdentifier(popover)] = shown
        guard !tracked.contains(where: { $0 === popover }) else { return }
        tracked.append(popover)
        popover.delegate = self
    }

    func register(button: NSStatusBarButton, popover: NSPopover, anchor: NSView) {
        byButton[ObjectIdentifier(button)] = (popover, anchor)
    }

    @objc func toggle(_ sender: NSStatusBarButton) {
        guard let entry = byButton[ObjectIdentifier(sender)] else { return }
        toggle(popover: entry.popover, relativeTo: entry.anchor)
    }

    func toggle(popover: NSPopover, relativeTo anchor: NSView) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard PanelClicks.mayShow(ObjectIdentifier(popover), lastClosed: lastClosed, now: ProcessInfo.processInfo.systemUptime) else { return }
        closeAll() // one open at a time
        onShown[ObjectIdentifier(popover)]?(true) // before it is shown, so that it opens at the size of its rows
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        installClickAwayMonitor()
    }

    func popoverWillClose(_ notification: Notification) {
        if let panel = notification.object as? NSPopover { lastClosed = (ObjectIdentifier(panel), ProcessInfo.processInfo.systemUptime) }
    }
    func popoverDidClose(_ notification: Notification) {
        if let panel = notification.object as? NSPopover, !panel.isShown { onShown[ObjectIdentifier(panel)]?(false) }
        if !tracked.contains(where: \.isShown) { removeClickAwayMonitor() }
    }

    func closeAll() {
        for popover in tracked where popover.isShown { popover.performClose(nil) }
    }

    /// A press on one of our own status items is not seen here (macOS 26): the panel's `.transient` behaviour
    /// closes it instead, and the item's action runs after that. `PanelClicks.mayShow` keeps it closed.
    private func installClickAwayMonitor() {
        guard clickAwayMonitor == nil else { return }
        clickAwayMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.closeAll()
        }
    }

    private func removeClickAwayMonitor() {
        if let monitor = clickAwayMonitor { NSEvent.removeMonitor(monitor) }
        clickAwayMonitor = nil
    }
}
