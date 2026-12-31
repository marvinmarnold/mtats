// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import MTatsPluginKit

/// Which items stand in the menu bar, and what they, the panel and Settings show. One list drives all three: the
/// store's widgets in their order, less those that are switched off.
public final class StatusBarController {
    /// The items that stand in the menu bar, by their saved names. None is ever hidden: a change removes them all and
    /// makes them again.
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
    private lazy var panel: Panel = {
        let panel = Panel(content: { [unowned self] in panelView() }, onChange: { [store, selection] in
            (selection.link, selection.showsStopped, selection.showsQuiet, selection.showsProjects) = (nil, false, false, false)
            store.panel(isOpen: $0, only: selection.only)
        })
        panel.onKey = { [unowned self] in key($0) }
        panel.onPress = { [unowned self] in openAt($0) }
        selection.save = { [settings] in settings.foldedSections = $0 }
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

    /// spec §6: disabling a Widget must make it disappear from the menu bar, not just stop updating.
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
        let looks = shown.map { settings.look(widgetID: $0.widget.id) }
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

    /// Takes every item off the bar and calls `done` 0.3 s later. Removing an item also deletes the place a person
    /// gave it, so the places are read first and put back before `done`.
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

    /// The same, for the quit: nothing is made afterwards. macOS 27 often starts an app again when it quits with
    /// items on the bar, or right after they went.
    func leaveMenuBar(then done: @escaping () -> Void) {
        guard !isLeaving else { return } // a second quit: the first one's `done` ends the app
        isLeaving = true
        takeDown("NSStatusItem ", then: done)
    }

    /// Opens the panel under the item that holds the widget, as a press on it would; an open one stays.
    func showPanel(widgetID: String) {
        guard panel.open == nil, let name = asked.first(where: { $0.ids.contains(widgetID) })?.name,
              let button = items[name]?.item.button else { return }
        panel.press(button)
    }

    // MARK: - What the panel and Settings show

    private var inPanel: [WidgetState] { shown.filter { selection.only.contains($0.widget.id) } }

    /// Before the panel of a pressed item is made: what it shows and what is folded. A widget alone is unfolded.
    private func openAt(_ button: NSStatusBarButton) {
        let name = items.first { $0.value.item.button === button }?.key
        let ids = asked.first { $0.name == name }?.ids ?? []
        selection.only = Set(ids)
        selection.folded = settings.foldedSections
        if ids.count == 1, selection.folded.contains(ids[0]) { selection.toggle(ids[0]) }
    }

    /// Down and up choose among the rows that open something; Return and Enter press the chosen one.
    private func key(_ code: UInt16) -> Bool {
        let links = PanelLayout.links(inPanel.map { ($0.widget.id, $0.rows) }, folded: selection.folded, showsStopped: selection.showsStopped,
                                     showsQuiet: selection.showsQuiet)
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
        func closing(_ act: @escaping () -> Void) -> () -> Void { { [weak self] in self?.panel.close(); act() } }
        return AnyView(PanelFrame(updates: updateControls, notice: opener.notice, checkForUpdates: closing { [updateControls] in updateControls?.checkForUpdates() },
                                  openSettings: closing { [weak self] in self?.openSettings() }, quit: closing { NSApp.terminate(nil) },
                                  selection: selection) {
            ForEach(self.inPanel, id: \.widget.id) { state in
                // Only a press on a row of the built-in agents widget counts as the person's own.
                let own = state.widget.id == "agents" && Bundle(for: type(of: state.widget)).bundlePath.hasPrefix(Bundle.main.bundlePath + "/")
                Observed { PanelSection(title: state.widget.displayName, icon: state.widget.icon, rows: state.rows, graph: state.graph, id: state.widget.id, severity: state.label.severity) }
                    .id(state.widget.id)
                    .environment(\.openURL, OpenURLAction { [weak self] url in
                        self?.panel.close()
                        self?.opener.open(url, inApp: own)
                        return .handled
                    })
            }
        })
    }

    /// Also reached by launching the app again (Spotlight/Finder) while it is already running.
    func openSettings(welcome: Bool = false) {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 280), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "mtats Settings"
            window.contentView = NSHostingView(rootView: SettingsView(settings: settings, loader: loader, store: store, updateControls: updateControls,
                                                                      welcome: welcome, onToggle: { [weak self] in self?.applyEnabledState() }, onMove: { [weak self] in self?.move($0, by: $1) }))
            window.isReleasedWhenClosed = false
            window.setContentSize(window.contentView?.fittingSize ?? window.frame.size) // every row, before it is centred
            window.center()
            settingsWindow = window
            // A closed window holds no view, so no reading is drawn for it.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.settingsWindow?.contentView = nil
                self?.settingsWindow = nil
            }
        }
        // An LSUIElement app is never frontmost, and a plain `activate()` is cooperative: it doesn't
        // take focus from the app you're in, so the window opened *behind* Chrome and looked like
        // the click did nothing (verified with a window-order probe). Bring it forward explicitly.
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }
}
