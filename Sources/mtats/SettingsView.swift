// Sources/mtats/SettingsView.swift
// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import MTatsPluginKit
import AgentsSettings

public struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var loader: PluginLoader
    let store: WidgetStore
    let updateControls: UpdateControls?
    var welcome = false
    let onToggle: () -> Void
    var onMove: (String, Int) -> Void = { _, _ in }

    private var ordered: [WidgetState] { settings.ordered(store.states) { $0.widget.id } }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if welcome { Text("Welcome to mtats. Make your menu bar yours; extras are under Plugins.").font(.title2.bold()) }
            if let updateControls {
                UpdateRow(reminder: updateControls.reminder, show: updateControls.checkForUpdates)
            }
            MenuBarPreview(states: ordered.filter { settings.isEnabled(widgetID: $0.widget.id) }, compact: settings.compactMenuBar == true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(shown, id: \.widget.id) { state in
                    let id = state.widget.id
                    WidgetCard(state: state, on: settings.isEnabled(widgetID: id), look: settings.look(widgetID: id), hasLoad: store.hasLoad(id),
                               toggle: { setEnabled(!settings.isEnabled(widgetID: id), id) },
                               choose: { settings.setLook($0, widgetID: id); onToggle() },
                               move: { step(id, $0) })
                        .draggable(id)
                        .dropDestination(for: String.self) { dropped, _ in drop(dropped.first, on: id) }
                }
            }
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Refresh", selection: Binding(
                        get: { settings.refreshInterval },
                        set: { settings.refreshInterval = $0; onToggle() }
                    )) {
                        ForEach(SettingsStore.speeds, id: \.self) { Text("\(Int($0)) s").tag($0) }
                    }.pickerStyle(.segmented)
                    Picker("Menu bar", selection: Binding(
                        get: { settings.compactMenuBar },
                        set: { settings.compactMenuBar = $0; onToggle() }
                    )) {
                        Text("Automatic").tag(Bool?.none)
                        Text("One item for each").tag(Bool?.some(false))
                        Text("One item for all").tag(Bool?.some(true))
                    }.help("Automatic: one item for all on a Mac whose only display has a notch, otherwise one for each.")
                    Toggle("Launch at login", isOn: Binding(
                        get: { settings.launchAtLoginEnabled },
                        set: { settings.launchAtLoginEnabled = $0 }
                    ))
                    Toggle("Look up public IP", isOn: Binding(
                        get: { settings.publicIPLookupEnabled },
                        set: { settings.publicIPLookupEnabled = $0; onToggle() }
                    )).help("Asks an outside service when you open any mtats panel, at most once in five minutes, never in Low Power Mode.")
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let updateControls {
                    VStack(alignment: .leading, spacing: 8) { UpdatesSection(controls: updateControls) }
                }
            }
            if ordered.contains(where: { $0.widget.id == "agents" }) {
                Text("Plugins").font(.headline).accessibilityAddTraits(.isHeader)
                AgentsSection(added: settings.isEnabled(widgetID: "agents")) { setEnabled($0, "agents") }
            }
            Divider()
            Text("Nothing in the menu bar? Look in System Settings, Menu Bar. macOS may be hiding mtats, or the app that first started it, such as Terminal.")
                .font(.caption).foregroundStyle(.secondary)
            // spec §4.2: a plugin that was skipped has a visible reason.
            ForEach(loader.diagnosticMessages, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Open Menu Bar Settings…") {
                    // An address that System Settings does not know opens it at its first page.
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!)
                }
                Spacer()
                // mtats is LSUIElement (no Dock icon, no app menu) — this is the only menu-bar
                // utility's usual way to quit that a user has, short of Activity Monitor.
                Button("Quit mtats") { NSApp.terminate(nil) }
            }
        }.padding(16).frame(width: 640).fixedSize(horizontal: false, vertical: true) // captions wrap
    }

    /// A plugin that was not added has no card.
    private var shown: [WidgetState] { ordered.filter { $0.widget.id != "agents" || settings.isEnabled(widgetID: "agents") } }

    private func setEnabled(_ on: Bool, _ id: String) {
        settings.setEnabled(on, widgetID: id)
        onToggle()
    }

    /// One card left or right, past any that are not shown.
    private func step(_ id: String, _ by: Int) {
        let ids = shown.map(\.widget.id)
        if let from = ids.firstIndex(of: id), ids.indices.contains(from + by) { drop(id, on: ids[from + by]) }
    }

    /// A dragged card takes the place of the one it is dropped on, one step at a time.
    private func drop(_ id: String?, on target: String) {
        let ids = ordered.map(\.widget.id)
        guard let id, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target), from != to else { return }
        for _ in 0..<abs(to - from) { onMove(id, to > from ? 1 : -1) }
    }
}

/// The person's own menu bar items, with the readings the store holds.
private struct MenuBarPreview: View {
    let states: [WidgetState]
    let compact: Bool
    var body: some View {
        HStack(spacing: compact ? 6 : 16) {
            ForEach(states, id: \.widget.id) { state in
                WidgetLabel(icon: state.widget.icon, lines: state.label.lines, severity: state.label.severity, name: state.widget.displayName,
                            look: state.label.look, loads: state.label.loads)
                    .transition(.scale.combined(with: .opacity))
            }
            if states.isEmpty { Text("Tap a card to add it").foregroundStyle(.secondary) }
        }
        .scaleEffect(1.25)
        .frame(maxWidth: .infinity).frame(height: 46)
        .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        .padding(14)
        .background(LinearGradient(colors: [.blue, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.7), in: RoundedRectangle(cornerRadius: 18))
        .animation(.spring(response: 0.35, dampingFraction: 0.65), value: states.map(\.widget.id))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu bar preview")
    }
}

/// One widget: a tap turns it on or off; the tiles choose its look.
private struct WidgetCard: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let state: WidgetState
    let on: Bool
    let look: BarLook
    let hasLoad: Bool
    let toggle: () -> Void
    let choose: (BarLook) -> Void
    let move: (Int) -> Void

    private var accent: Color {
        ["cpu": .blue, "ram": .purple, "network": .teal, "gpu": .pink, "disk": .orange, "battery": .green, "agents": .indigo][state.widget.id] ?? .accentColor
    }

    private func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    var body: some View {
        let name = state.widget.displayName
        VStack(spacing: 6) {
            Button { tap(); toggle() } label: {
                VStack(spacing: 4) {
                    WidgetIcon(name: state.widget.icon, side: 22).font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(on ? .white : accent).frame(width: 38, height: 38)
                        .background(on ? accent : accent.opacity(0.15), in: Circle())
                        .scaleEffect(on ? 1 : 0.85)
                    Text(name).font(.headline).lineLimit(1)
                    Text(on ? state.label.lines.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " · ") : "Off")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityValue(on ? "on" : "off")
            .accessibilityAddTraits(.isToggle)
            HStack(spacing: 4) {
                if on && hasLoad {
                    ForEach(BarLook.allCases, id: \.self) { choice in
                        Button { tap(); choose(choice) } label: {
                            WidgetLabel(icon: state.widget.icon, lines: choice == .text ? [Line("42%")] : [], severity: .normal,
                                        look: choice, loads: (1...24).map { 0.25 + Double($0 * 7 % 11) / 16 })
                                .fixedSize().scaleEffect(choice == .text ? 0.85 : 0.8).frame(maxWidth: .infinity).frame(height: 24)
                                .background(accent.opacity(choice == look ? 0.25 : 0.06), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(accent, lineWidth: choice == look ? 1.5 : 0))
                        }
                        .buttonStyle(.plain)
                        .help(choice.rawValue.capitalized)
                        .accessibilityLabel("\(name) as \(choice.rawValue)")
                        .accessibilityAddTraits(choice == look ? .isSelected : [])
                    }
                }
            }.frame(height: 24)
            HStack {
                ForEach([-1, 1], id: \.self) { step in
                    if step > 0 { Spacer() }
                    Button { move(step) } label: { Image(systemName: step < 0 ? "chevron.left" : "chevron.right") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Move \(name) \(step < 0 ? "up" : "down")")
                }
            }
        }
        .padding(8)
        .background(accent.opacity(on ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent.opacity(on ? 0.6 : 0.2)))
        .help("Click to turn on or off. Drag to reorder.")
        .animation(still ? nil : .spring(response: 0.3, dampingFraction: 0.5), value: on)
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
        Button("Check for Updates…") { controls.checkForUpdates() }
            .disabled(!controls.canCheckForUpdates)
        Toggle("Automatically check for updates", isOn: Binding(
            get: { controls.automaticallyChecks },
            set: { controls.automaticallyChecks = $0 }
        ))
        Toggle("Receive beta updates", isOn: $receivesBeta)
        let info = Bundle.main.infoDictionary
        Text("Version \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
            .foregroundStyle(.secondary)
    }
}
