// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import MTatsPluginKit

/// Which items stand in the menu bar, and what they, the panel and Settings show. One list drives all three: the store's widgets in their order, less those that are switched off.
public final class StatusBarController {
    /// SPIKE: -spike 0 as before, 1 gives freed pages back, 2 also drops caches and the Settings window.
    static let spike = UserDefaults.standard.integer(forKey: "spike")
    static func relieve() {
        guard spike > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { print("SPIKE relief \(malloc_zone_pressure_relief(nil, 0))") }
    }
    /// The items that stand in the menu bar, by their saved names. None is ever hidden: a change removes them all and makes them again.
    private(set) var items: [String: BarItem] = [:]
    /// The groups last asked for: during a change no item stands for them.
    private var asked: [(name: String, ids: [String])] = []
    /// A new look is a new width, so the items are made again for it.
    private var askedLooks: [BarLook] = []
    /// The app is quitting: the items are gone and none may come back.
    private var isLeaving = false
    /// Saved places read before a change and not yet written back, and the timer that will write them.
    private var places: [String: Any] = [:]
    private var writeBack: Timer?
    private var settingsWindow: NSWindow?
    let opener = AgentOpener()
    private let settings: SettingsStore
    private let loader: PluginLoader
    private let updateControls: UpdateControls?
    private let store: WidgetStore
    private let selection = PanelSelection()
    static let isHelper = Bundle.main.bundleIdentifier?.hasSuffix(".panel") == true
    private let link = SpikeLink()
    private var spikePanel: NSPanel?
    private var spikeMonitors: [Any?] = []
    /// In the app: what was in front when the item was pressed, to give the front back to after an alert.
    private var spikeBefore: NSRunningApplication?
    var spikeClosed: () -> Void = {}
    private lazy var panel: Panel = {
        let panel = Panel(content: { [unowned self] in panelView() }, onChange: { [store, selection] in
            (selection.link, selection.showsStopped) = (nil, false)
            store.panel(isOpen: $0, only: Set(selection.only))
            if !$0 { Self.relieve() }
        })
        panel.onKey = { [unowned self] in key($0) }
        panel.onPress = { [unowned self] in openAt($0, $1) }
        selection.save = { [settings] in settings.foldedSections = $0 }
        if Self.spike >= 3, !Self.isHelper {
            self.store.spikeTook = { [unowned self] in if link.isOpen { spikeSend($0) } }
            link.onClosed = { [unowned self] in if Self.spike == 4 { self.store.panel(isOpen: false) } }
            link.onOpen = { [unowned self] in if let url = URL(string: $0) { spikeOpen(url) { self.opener.open(url, inApp: false) } } }
            panel.remote = { [unowned self] button in
                guard let window = button.window else { return }
                switch PanelPress.answer(isOpen: link.isOpen, closedAt: link.closedAt, now: ProcessInfo.processInfo.systemUptime) {
                case .close: return link.send("close")
                case .nothing: return
                case .open: break
                }
                spikeBefore = NSWorkspace.shared.frontmostApplication
                if Self.spike == 4 {
                    selection.only = shown.map(\.widget.id)
                    self.store.panel(isOpen: true, only: Set(selection.only))
                    shown.forEach(spikeSend)
                }
                link.send("show \(window.frame.midX) \(window.frame.minY)")
            }
        }
        return panel
    }()

    init(settings: SettingsStore, loader: PluginLoader, updateControls: UpdateControls? = nil, store: WidgetStore? = nil) {
        self.settings = settings
        self.store = store ?? WidgetStore(settings: settings)
        self.loader = loader
        self.updateControls = updateControls
        // While displays change the system can name none for a moment: that says nothing about the layout.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            if !NSScreen.screens.isEmpty { self?.layOut() }
        }
    }

    /// Called once, with every widget in its order.
    public func present(widgets: [MTatsWidget]) {
        for widget in widgets { _ = store.add(widget) }
        layOut()
    }

    /// A widget that is switched off leaves the menu bar, and does not only stop updating.
    public func applyEnabledState() {
        store.settingsChanged()
        layOut()
    }

    // MARK: - The items

    private var shown: [WidgetState] {
        settings.ordered(store.states) { $0.widget.id }.filter { settings.isEnabled(widgetID: $0.widget.id) }
    }

    /// One place up (-1) or down (1) in the list. In separate items the two also trade their saved places.
    func move(_ id: String, by step: Int) {
        guard let other = settings.move(id, by: step, in: store.states.map(\.widget.id)) else { return }
        applyEnabledState()
        let keys = [id, other].map { "NSStatusItem Preferred Position mtats.widget.\($0)" }
        if let mine = places[keys[0]], let theirs = places[keys[1]] { (places[keys[0]], places[keys[1]]) = (theirs, mine) }
    }

    /// Both layouts in one path.
    private func layOut() {
        guard !isLeaving else { return }
        let compact = BarLayout.isCompact(asked: settings.compactMenuBar, notches: NSScreen.screens.map { $0.safeAreaInsets.top > 0 })
        let groups = BarLayout.groups(shown.map(\.widget.id), compact: compact)
        let looks = groups.flatMap(\.ids).map(settings.look(widgetID:))
        guard !groups.elementsEqual(asked, by: { $0 == $1 }) || looks != askedLooks else { return }
        (asked, askedLooks) = (groups, looks)
        // With no item on the bar and no change under way, as at launch, there is nothing to wait for.
        if items.isEmpty, writeBack?.isValid != true { makeItems() } else { takeDown { [self] in makeItems() } }
    }

    /// In the list's order, which is all that places items that nobody dragged.
    private func makeItems() {
        let (defaults, key) = (UserDefaults.standard, "NSStatusItem Preferred Position mtats.") // a new compact item takes the rightmost place, the smallest number
        for stored in ["Visible", "VisibleCC"] { defaults.removeObject(forKey: "NSStatusItem \(stored) mtats.compact") } // 0.2 hid it: an item named under that loses its place
        if let all = asked.first(where: { $0.name == "mtats.compact" }), defaults.object(forKey: key + "compact") == nil,
           let right = all.ids.compactMap({ defaults.object(forKey: key + "widget." + $0) as? Double }).min() { defaults.set(right, forKey: key + "compact") }
        for group in asked {
            items[group.name] = BarItem(name: group.name, widgets: shown.filter { group.ids.contains($0.widget.id) }, panel: panel)
        }
    }

    /// Takes every item off the bar and calls `done` 0.3 s later. Removing an item also deletes the place a person gave it, so the places are read first and put back before `done`.
    private func takeDown(_ keys: String = "NSStatusItem Preferred Position ", then done: @escaping () -> Void) {
        panel.close()
        let defaults = UserDefaults.standard
        // A change that follows another within 0.3 s finds places deleted already: the ones held win, and one timer
        // writes them all, 0.3 s after the last change.
        places.merge(defaults.dictionaryRepresentation().filter { $0.key.hasPrefix(keys) }) { held, _ in held }
        items.values.forEach { NSStatusBar.system.removeStatusItem($0.item) }
        items = [:]
        writeBack?.invalidate()
        let timer = Timer(timeInterval: 0.3, repeats: false) { [self] _ in
            places.forEach { defaults.set($0.value, forKey: $0.key) }
            places = [:]
            done()
        }
        writeBack = timer
        RunLoop.main.add(timer, forMode: .common) // while quitting, AppKit waits for the reply in a mode of its own
    }

    /// The same, for the quit: nothing is made afterwards. macOS 27 often starts an app again when it quits with items on the bar, or right after they went.
    func leaveMenuBar(then done: @escaping () -> Void) {
        guard !isLeaving else { return } // a second quit: the first one's `done` ends the app
        isLeaving = true
        takeDown("NSStatusItem ", then: done)
    }

    // MARK: - SPIKE: the helper's side

    private var spikeContent: NSViewController?

    /// In the app: one widget as one JSON line.
    private func spikeSend(_ state: WidgetState) {
        let data = store.spikeData(state)
        let message = SpikeMessage(id: state.widget.id, name: state.widget.displayName, icon: state.widget.icon, reading: data.reading,
                                   times: data.graph.map(\.time), values: data.graph.map(\.value))
        guard let json = try? JSONEncoder().encode(message) else { return }
        link.write("data " + String(decoding: json, as: UTF8.self))
    }

    /// In the helper: it draws what it gets and samples nothing.
    func spikeTake(_ json: String) {
        guard let message = try? JSONDecoder().decode(SpikeMessage.self, from: Data(json.utf8)) else { return print("SPIKE bad line") }
        let state = store.states.first { $0.widget.id == message.id } ?? store.add(SpikeStub(message))
        store.spikeFeed(state, message.reading, zip(message.times, message.values).map { Sample(time: $0, value: $1) })
        guard let window = spikePanel, let view = spikeContent?.view else { return }
        DispatchQueue.main.async {
            let size = view.fittingSize
            guard size != window.frame.size else { return }
            view.frame.size = size
            window.setFrame(NSRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: size.width, height: size.height), display: true)
        }
    }

    func spikeShow(midX: Double, top: Double) {
        spikeClose()
        selection.only = shown.map(\.widget.id)
        selection.folded = settings.foldedSections
        (selection.link, selection.showsStopped) = (nil, false)
        if Self.spike == 3 { store.panel(isOpen: true, only: Set(selection.only)) }
        let controller = NSHostingController(rootView: panelView())
        controller.sizingOptions = [.preferredContentSize]
        let window = SpikePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        (window.backgroundColor, window.isOpaque, window.hasShadow) = (.clear, false, true)
        let size = controller.view.fittingSize
        let ground: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.contentView = controller.view
            ground = glass
        } else {
            let effect = NSVisualEffectView()
            effect.addSubview(controller.view)
            ground = effect
        }
        window.contentView = ground
        controller.view.frame = NSRect(origin: .zero, size: size)
        var right: CGFloat = CGFloat(midX)
        for screen in NSScreen.screens where screen.frame.minX <= right && right <= screen.frame.maxX { right = screen.visibleFrame.maxX; break }
        let x: CGFloat = min(CGFloat(midX) - size.width / 2, right - size.width - 8)
        window.setFrame(NSRect(x: x, y: CGFloat(top) - size.height - 4, width: size.width, height: size.height), display: true)
        spikePanel = window
        spikeContent = controller
        window.allowsToolTipsWhenApplicationIsInactive = true
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if spikeMode == 1 { NSApp.activate(ignoringOtherApps: true) }
        spikeLog("shown key=\(window.isKeyWindow) active=\(NSApp.isActive) front=\(spikeFront())")
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event -> NSEvent? in
            guard let self, event.window === self.spikePanel else { return event }
            if event.keyCode == 53 { spikeLog("key 53"); self.spikeClose(); return nil }
            return self.key(event.keyCode) ? nil : event
        }
        let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] (_: NSEvent) in self?.spikeClose() }
        spikeMonitors = [keys, clicks]
    }

    func spikeClose(deactivate: Bool = true) {
        guard let window = spikePanel else { return }
        spikeLog("closed")
        spikeMonitors.compactMap { $0 }.forEach(NSEvent.removeMonitor)
        spikeMonitors = []
        window.orderOut(nil)
        window.contentView = nil
        spikePanel = nil
        spikeContent = nil
        if Self.spike == 3 { store.panel(isOpen: false) }
        if spikeMode == 1, deactivate, !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { NSApp.deactivate() }
        spikeClosed()
    }

    // MARK: - What the panel and Settings show

    private var inPanel: [WidgetState] { selection.only.compactMap { id in shown.first { $0.widget.id == id } } }

    /// Before the panel of a pressed item is made: what it shows and what is folded. A widget alone is unfolded.
    private func openAt(_ button: NSStatusBarButton, _ pressed: String?) {
        let name = items.first { $0.value.item.button === button }?.key
        let ids = pressed.map { [$0] } ?? asked.first { $0.name == name }?.ids ?? []
        // SPIKE: the proof's popover shows every widget, as the helper's panel does, whatever label was pressed.
        selection.only = spikeLinks ? shown.map(\.widget.id) : BarLayout.opened(ids, shown: shown.map(\.widget.id))
        selection.folded = settings.foldedSections
        if ids.count == 1, selection.folded.contains(ids[0]) { selection.toggle(ids[0]) }
    }

    /// Down and up choose among the rows that open something; Return and Enter press the chosen one.
    private func key(_ code: UInt16) -> Bool {
        defer { spikeLog("key \(code) link=\(selection.link ?? "-")") }
        let links = PanelLayout.links(inPanel.map { ($0.widget.id, $0.rows) }, folded: selection.folded, showsStopped: selection.showsStopped)
        switch code {
        case 125, 126: selection.link = PanelSelection.step(links, from: selection.link, by: code == 125 ? 1 : -1)
        case 36, 76:
            guard let link = selection.link, links.contains(link) else { return false }
            selection.presses += 1
        default: return false
        }
        return true
    }

    private func panelView() -> AnyView {
        // The panel goes first, so that it is not in front of what the button opens.
        func closing(_ act: @escaping () -> Void) -> () -> Void { { [weak self] in self?.panel.close(); self?.spikeClose(deactivate: false); act() } }
        return AnyView(PanelFrame(updates: updateControls, notice: opener.notice, checkForUpdates: closing { [updateControls] in updateControls?.checkForUpdates() },
                                  openSettings: closing { [weak self] in self?.openSettings() }, quit: closing { NSApp.terminate(nil) },
                                  selection: selection) {
            ForEach(self.inPanel, id: \.widget.id) { state in
                // Only a press on a row of the built-in agents widget counts as the person's own.
                let own = state.widget.id == "agents" && Bundle(for: type(of: state.widget)).bundlePath.hasPrefix(Bundle.main.bundlePath + "/")
                Observed { PanelSection(title: state.widget.displayName, icon: state.widget.icon, rows: state.rows, graph: state.graph, id: state.widget.id, severity: state.label.severity) }
                    .environment(\.openURL, OpenURLAction { [weak self] url in
                        if Self.isHelper {
                            self?.spikeReport(url)
                            return .handled
                        }
                        self?.panel.close()
                        self?.spikeOpen(url) { self?.opener.open(url, inApp: own) }
                        return .handled
                    })
            }
        })
    }

    /// SPIKE, in the helper: hands a pressed link to the app. With 2, a link that ends in an alert or a window of the
    /// app first activates the helper, which only an active app can yield from, and then yields to the app.
    private func spikeReport(_ url: URL) {
        let handsOver = spikeMode == 2 && ["proof-update", "proof-alert"].contains(url.lastPathComponent)
        func report(_ tries: Int) {
            if handsOver, !NSApp.isActive, tries > 0 { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { report(tries - 1) } }
            if handsOver || spikeMode == 1 { NSApp.yieldActivation(toApplicationWithBundleIdentifier: String((Bundle.main.bundleIdentifier ?? "").dropLast(".panel".count))) }
            if handsOver { spikeLog("yield active=\(NSApp.isActive)") }
            spikeLog("open \(url.absoluteString)")
            print("open \(url.absoluteString)")
            spikeClose(deactivate: false)
        }
        if handsOver { NSApp.activate(ignoringOtherApps: true) }
        report(20)
    }

    /// SPIKE: the three proof links do what the opener, Sparkle and the opener's alert do; others go to `open`.
    private func spikeOpen(_ url: URL, else open: () -> Void) {
        spikeLog("open \(url.absoluteString)")
        let name = url.lastPathComponent
        guard name.hasPrefix("proof-") else { return open() }
        DispatchQueue.main.async { [unowned self] in
            if spikeMode == 1 || (spikeMode == 2 && name != "proof-terminal") { NSApp.activate(ignoringOtherApps: true) }
            switch name {
            case "proof-terminal":
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), configuration: .init())
            case "proof-update":
                updateControls?.checkForUpdates()
            case "proof-alert":
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Proof"
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Open")
                alert.layout()
                alert.buttons[0].keyEquivalent = "\r"
                alert.buttons[1].keyEquivalent = ""
                alert.window.initialFirstResponder = alert.buttons[0]
                spikeLog("alert active=\(NSApp.isActive)")
                spikeLog("alert answer=\(alert.runModal() == .alertSecondButtonReturn ? "open" : "cancel")")
                if spikeMode == 2, Self.spike >= 3, let previous = spikeBefore {
                    alert.window.orderOut(nil)
                    NSApp.yieldActivation(to: previous)
                    previous.activate()
                }
            default: break
            }
        }
    }

    /// Also reached by launching the app again (Spotlight/Finder) while it is already running. The window stays where
    /// the person put it, but its view tree goes when it is closed and is made again at the next opening.
    func openSettings(welcome: Bool = false) {
        if Self.spike >= 3, !Self.isHelper {
            if Self.spike == 4 { shown.forEach(spikeSend) }
            if #available(macOS 14.0, *) { NSApp.yieldActivation(toApplicationWithBundleIdentifier: (Bundle.main.bundleIdentifier ?? "") + ".panel") }
            return link.send("settings")
        }
        let window = settingsWindow ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 280), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        if !(window.contentView is NSHostingView<SettingsView>) {
            window.contentView = NSHostingView(rootView: SettingsView(settings: settings, loader: loader, store: store, updateControls: updateControls,
                                                                      welcome: welcome, onToggle: { [weak self] in self?.applyEnabledState() }, onMove: { [weak self] in self?.move($0, by: $1) }))
            window.setContentSize(window.contentView?.fittingSize ?? window.frame.size) // every row, before it is centred
        }
        if settingsWindow == nil {
            window.title = "mtats Settings"
            window.isReleasedWhenClosed = false
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak window, weak self] _ in
                DispatchQueue.main.async {
                    guard window?.isVisible == false else { return }
                    window?.contentView = nil
                    if Self.spike > 1 { self?.settingsWindow = nil }
                    Self.relieve()
                }
            }
            window.center()
            settingsWindow = window
        }
        // A plain `activate()` is cooperative: the window would open behind the app in front.
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            spikeLog("settings active=\(NSApp.isActive) key=\(NSApp.keyWindow?.title ?? "none") front=\(spikeFront())")
        }
    }
}
