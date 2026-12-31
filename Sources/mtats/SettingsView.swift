// Sources/mtats/SettingsView.swift
// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import MTatsPluginKit
import AgentsSettings

/// The plugins that have settings, by their widget's id: each gets a page. A second plugin adds a line here.
private let pluginPages: [String: (SettingsStore, _ changed: @escaping () -> Void) -> AnyView] = [
    "agents": { settings, changed in
        AnyView(Group {
            Section { AgentsSection(added: settings.isAdded("agents")) { settings.setAdded($0); changed() } }
            if settings.isAdded("agents") { Section { DailySummarySection() } }
            // ---- Further sections of the mAgents page go here ----
        })
    }
]

public struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var loader: PluginLoader
    let store: WidgetStore
    let updateControls: UpdateControls?
    var welcome = false
    let onToggle: () -> Void
    var onMove: (String, Int) -> Void = { _, _ in }
    @State var page = "" // "" is Menu Bar, "general" is General, otherwise a widget's id

    private var ordered: [WidgetState] { settings.ordered(store.states) { $0.widget.id } }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Page", selection: $page) {
                Text("Menu Bar").tag("")
                ForEach(ordered.filter { pluginPages[$0.widget.id] != nil }, id: \.widget.id) { Text($0.widget.displayName).tag($0.widget.id) }
                Text("General").tag("general")
            }.pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 12)
            if page.isEmpty {
                if welcome { Text("mtats is in your menu bar. Choose what it shows.").padding(.top, 12) }
                preview.padding(.horizontal, 20).padding(.top, 12)
            }
            Form { if page.isEmpty { menuBarPage } else if let plugin = pluginPages[page] { plugin(settings, onToggle) } else { generalPage } }.formStyle(.grouped).controlSize(.small).contentMargins(.vertical, -10, for: .scrollContent).scrollBounceBehavior(.basedOnSize)
        }.frame(width: 500).fixedSize(horizontal: false, vertical: true)
    }

    /// The person's own items, as wide as they are in the bar.
    private var preview: some View {
        let on = ordered.filter { settings.isEnabled(widgetID: $0.widget.id) }
        let compact = BarLayout.isCompact(asked: settings.compactMenuBar, notches: NSScreen.screens.map { $0.safeAreaInsets.top > 0 })
        return HStack {
            Text("Preview").font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: compact ? 3 : 12) {
                ForEach(on, id: \.widget.id) { state in
                    Observed { WidgetLabel(icon: state.widget.icon, lines: state.label.lines, severity: state.label.severity,
                                           look: state.label.look, loads: state.label.loads, asks: state.label.asks, runsOut: state.label.runsOut) }.fixedSize()
                }
            }.frame(maxWidth: .infinity, alignment: .trailing).clipped()
        }
        .padding(.horizontal, 8).frame(height: 28)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: " + (on.isEmpty ? "nothing" : on.map(\.widget.displayName).joined(separator: ", ")))
    }

    @ViewBuilder private var menuBarPage: some View {
        Section {
            ForEach(shown, id: \.widget.id) { state in
                let id = state.widget.id
                WidgetRow(state: state, store: store,
                          on: Binding(get: { settings.isEnabled(widgetID: id) }, set: { settings.setEnabled($0, widgetID: id); onToggle() }),
                          look: Binding(get: { settings.look(widgetID: id) }, set: { settings.setLook($0, widgetID: id); onToggle() }),
                          move: { step(id, $0) })
                    .dropDestination(for: String.self) { dropped, _ in drop(dropped.first, on: id) }
            }
        }
        Section {
            Picker("Layout", selection: Binding(
                get: { settings.compactMenuBar },
                set: { settings.compactMenuBar = $0; onToggle() }
            )) {
                Text("Automatic").tag(Bool?.none)
                Text("One item for each").tag(Bool?.some(false))
                Text("One item for all").tag(Bool?.some(true))
            }.help("Automatic: one item for all on a Mac whose only display has a notch, otherwise one for each.")
            LabeledContent("Refresh every") {
                Picker("Refresh every", selection: Binding(
                    get: { settings.refreshInterval },
                    set: { settings.refreshInterval = $0; onToggle() }
                )) {
                    ForEach(SettingsStore.speeds, id: \.self) { Text("\(Int($0)) s").tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
        if !loader.diagnosticMessages.isEmpty {
            Section("Plugins") {
                // spec §4.2: a plugin that was skipped has a visible reason.
                ForEach(loader.diagnosticMessages, id: \.self) { Text($0).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        Section {
            LabeledContent {
                Button("Open Menu Bar Settings…") {
                    // An address that System Settings does not know opens it at its first page.
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!)
                }
            } label: {
                Text("Nothing in the menu bar?")
                Text("macOS may be hiding mtats, or the app that first started it, such as Terminal.")
            }
        }
    }

    @ViewBuilder private var generalPage: some View {
        Section {
            Toggle("Launch at login", isOn: Binding(
                get: { settings.launchAtLoginEnabled },
                set: { settings.launchAtLoginEnabled = $0 }
            ))
            Toggle("Look up public IP", isOn: Binding(
                get: { settings.publicIPLookupEnabled },
                set: { settings.publicIPLookupEnabled = $0; onToggle() }
            )).help("Asks an outside service when you open any mtats panel, at most once in five minutes, never in Low Power Mode.")
        }
        Section {
            if let updateControls { UpdatesSection(controls: updateControls) } else { VersionLabel() }
        }
        Section {
            HStack {
                Spacer()
                // mtats is LSUIElement (no Dock icon, no app menu) — this is the only menu-bar
                // utility's usual way to quit that a user has, short of Activity Monitor.
                Button("Quit mtats") { NSApp.terminate(nil) }
            }
        }
    }

    /// A plugin that was not added has no row.
    private var shown: [WidgetState] { ordered.filter { settings.isAdded($0.widget.id) } }

    /// One row up or down, past any that are not shown.
    private func step(_ id: String, _ by: Int) {
        let ids = shown.map(\.widget.id)
        if let from = ids.firstIndex(of: id), ids.indices.contains(from + by) { drop(id, on: ids[from + by]) }
    }

    /// A dragged row takes the place of the one it is dropped on, one step at a time.
    private func drop(_ id: String?, on target: String) {
        let ids = ordered.map(\.widget.id)
        guard let id, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target), from != to else { return }
        for _ in 0..<abs(to - from) { onMove(id, to > from ? 1 : -1) }
    }
}

/// One widget: its place, its look and its switch.
private struct WidgetRow: View {
    let state: WidgetState
    let store: WidgetStore
    @Binding var on: Bool
    @Binding var look: BarLook
    let move: (Int) -> Void
    var body: some View {
        let name = state.widget.displayName
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).frame(width: 12, height: 20).contentShape(Rectangle())
                .draggable(state.widget.id)
                .focusable()
                .onKeyPress(keys: [.upArrow, .downArrow]) { move($0.key == .upArrow ? -1 : 1); return .handled }
                .help("Drag, or press the up and down arrow keys")
                .accessibilityLabel("Order of \(name)")
                .accessibilityAdjustableAction { move($0 == .increment ? -1 : 1) }
            Group {
                WidgetIcon(name: state.widget.icon, side: 15).frame(width: 20)
                Text(name)
            }.foregroundStyle(on ? .primary : .secondary).accessibilityHidden(true) // the switch has the name
            Spacer()
            // A load comes with a reading, so the label is watched until there is one.
            if on, store.hasLoad(state.widget.id) || state.label.look != .text {
                Picker("\(name) in the menu bar", selection: $look) {
                    ForEach(BarLook.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Toggle(name, isOn: $on).toggleStyle(.switch).labelsHidden()
        }.frame(height: 20).padding(.vertical, -4) // the same with and without the look; the first page stays within 700
    }
}

/// Nothing until the updater has an update waiting. Never disabled: the updater brings that update to the front.
struct UpdateRow: View {
    @ObservedObject var reminder: UpdateReminder
    let show: () -> Void
    var body: some View {
        if reminder.updateAvailable {
            Button("Update available", action: show).buttonStyle(.link)
        }
    }
}

private struct UpdatesSection: View {
    @ObservedObject var controls: UpdateControls
    @AppStorage(UpdateChannel.key) private var receivesBeta = UpdateChannel.receivesBeta(defaults: .standard)
    var body: some View {
        Toggle("Automatically check for updates", isOn: Binding(
            get: { controls.automaticallyChecks },
            set: { controls.automaticallyChecks = $0 }
        ))
        Toggle("Receive beta updates", isOn: $receivesBeta)
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                VersionLabel()
                UpdateRow(reminder: controls.reminder, show: controls.checkForUpdates)
            }
            Spacer()
            Button("Check for Updates…") { controls.checkForUpdates() }
                .disabled(!controls.canCheckForUpdates)
        }
    }
}

private struct VersionLabel: View {
    var body: some View {
        let info = Bundle.main.infoDictionary
        Text("Version \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
            .foregroundStyle(.secondary)
    }
}
