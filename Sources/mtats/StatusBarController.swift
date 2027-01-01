// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import MTatsPluginKit

/// Which items stand in the menu bar, and what they, the panel and Settings show. One list drives all three: the store's widgets in their order, less those that are switched off.
public final class StatusBarController {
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
    private let content = PanelContent()
    private let link = PanelLink(program: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Panel.app/Contents/MacOS/mtats"))
    private var selection: PanelSelection { content.selection }
    private lazy var panel: Panel = {
        let panel = Panel(content: { [unowned self] in panelView() }, onChange: { [store, selection = content.selection] in
            (selection.link, selection.showsStopped) = (nil, true)
            store.panel(isOpen: $0, only: Set(selection.only))
        })
        panel.onKey = { [content] in content.key($0) }
        panel.onPress = { [unowned self] in openAt($0, $1) }
        selection.save = { [settings] in settings.foldedSections = $0 }
        content.shown = { [unowned self] in shown }
        connect(panel)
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

    // MARK: - What the panel and Settings show

    /// Before the panel of a pressed item is made: what it shows and what is folded. A widget alone is unfolded.
    private func openAt(_ button: NSStatusBarButton, _ pressed: String?) {
        let name = items.first { $0.value.item.button === button }?.key
        let ids = pressed.map { [$0] } ?? asked.first { $0.name == name }?.ids ?? []
        selection.only = BarLayout.opened(ids, shown: shown.map(\.widget.id))
        selection.folded = settings.foldedSections
        if ids.count == 1, selection.folded.contains(ids[0]) { selection.toggle(ids[0]) }
    }

    private func panelView() -> AnyView {
        // The panel goes first, so that it is not in front of what the button opens.
        func closing(_ act: @escaping () -> Void) -> () -> Void { { [weak self] in self?.panel.close(); act() } }
        return content.view(updates: updateControls?.reminder, notice: opener.notice, checkForUpdates: closing { [updateControls] in updateControls?.checkForUpdates() },
                            openSettings: closing { [weak self] in self?.openSettings() }, quit: closing { NSApp.terminate(nil) }) { [weak self] url, state in
            self?.panel.close()
            self?.opener.open(url, inApp: Self.isOwn(state))
        }
    }

    /// Only a press on a row of the built-in agents widget counts as the person's own.
    private static func isOwn(_ state: WidgetState) -> Bool {
        state.widget.id == "agents" && Bundle(for: type(of: state.widget)).bundlePath.hasPrefix(Bundle.main.bundlePath + "/")
    }

    // MARK: - The panel helper

    private func connect(_ panel: Panel) {
        panel.link = link
        link.hello = { [unowned self] in
            .hello(domain: Bundle.main.bundleIdentifier ?? "", widgets: store.states.map { PanelWidget(id: $0.widget.id, name: $0.widget.displayName, icon: $0.widget.icon) })
        }
        link.messages = { [unowned self] item, opening in
            let widgets = selection.only.compactMap { id in shown.first { $0.widget.id == id }.map(store.held) }
            return [.facts(notice: opener.notice, updateWaiting: updateControls?.reminder.updateAvailable ?? false, hasUpdates: updateControls != nil),
                    .show(PanelShow(opening: opening, item: item, widgets: widgets, folded: selection.folded))]
        }
        store.onShown = { [link] in if link.isOpen { link.send(.reading($0)) } }
        link.received = { [unowned self] message in
            switch message {
            case .open(let url, let widget):
                // A link is the person's own only when the built-in agents widget holds it in its rows.
                let own = shown.contains { $0.widget.id == widget && Self.isOwn($0) && $0.rows.contains { $0.link.flatMap(URL.init(string:)) == url } }
                panel.close()
                opener.open(url, inApp: own, front: link.previous)
            case .folded(let folded):
                settings.foldedSections = folded
                selection.folded = folded
            case .openSettings:
                panel.close()
                openSettings()
            case .checkForUpdates:
                panel.close()
                // The updater's window closes: the front goes back to where it was.
                updateControls?.reminder.finished = { [previous = link.previous] in
                    guard NSApp.isActive, let previous else { return }
                    NSApp.yieldActivation(to: previous)
                    previous.activate()
                }
                updateControls?.checkForUpdates()
            case .quit: NSApp.terminate(nil)
            case .shown, .closed: break
            }
        }
    }

    /// Opens the panel once for the smoke test, which says who drew it.
    func smokePanel(_ drew: @escaping (String) -> Void) {
        link.drew = { [weak self] in drew($0); self?.panel.close() }
        items.values.first?.item.button.map(panel.press)
    }

    /// Also reached by launching the app again (Spotlight/Finder) while it is already running. The window stays where the person put it, but its view tree goes when it is closed and is made again at the next opening.
    func openSettings(welcome: Bool = false) {
        let window = settingsWindow ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 280), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        if !(window.contentView is NSHostingView<SettingsView>) {
            DispatchQueue.main.async { window.makeFirstResponder(nil) } // no focus ring before a key; Tab still works
            window.contentView = NSHostingView(rootView: SettingsView(settings: settings, loader: loader, store: store, updateControls: updateControls,
                                                                      welcome: welcome, panelNote: link.note, onToggle: { [weak self] in self?.applyEnabledState() }, onMove: { [weak self] in self?.move($0, by: $1) }))
            window.setContentSize(window.contentView?.fittingSize ?? window.frame.size) // every row, before it is centred
        }
        if settingsWindow == nil {
            window.title = "mtats Settings"
            window.isReleasedWhenClosed = false
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak window] _ in
                DispatchQueue.main.async { if window?.isVisible == false { window?.contentView = nil } }
            }
            window.center()
            settingsWindow = window
        }
        // A plain `activate()` is cooperative: the window would open behind the app in front.
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }
}
