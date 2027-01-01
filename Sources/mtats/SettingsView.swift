// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import UserNotifications
import MTatsPluginKit

public struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var loader: PluginLoader
    let store: WidgetStore
    let updateControls: UpdateControls?
    var welcome = false
    var panelNote: String? = nil
    let onToggle: () -> Void
    var onMove: (String, Int) -> Void = { _, _ in }
    @State var page = "" // "" is Menu Bar, "general" is General, "agents" is that plugin's
    @AppStorage("agentsDailySummary") private var dailySummary = true // DailySummary reads it
    @State private var notificationsDenied = false

    private var ordered: [WidgetState] { settings.ordered(store.states) { $0.widget.id } }

    /// A setting that the items have to hear of.
    private func applied<Value>(_ key: ReferenceWritableKeyPath<SettingsStore, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: key] }, set: { settings[keyPath: key] = $0; onToggle() })
    }

    private func enabled(_ id: String) -> Binding<Bool> {
        Binding(get: { settings.isEnabled(widgetID: id) }, set: { settings.setEnabled($0, widgetID: id); onToggle() })
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Page", selection: $page) {
                Text("Menu Bar").tag("")
                ForEach(ordered.filter { $0.widget.id == "agents" }, id: \.widget.id) { Text($0.widget.displayName).tag($0.widget.id) }
                Text("General").tag("general")
            }.pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 12)
            if page.isEmpty {
                if welcome { Text("mtats is in your menu bar. Choose what it shows.").padding(.top, 12) }
                preview.padding(.horizontal, 20).padding(.top, 12)
            }
            Form {
                if page.isEmpty { menuBarPage } else if page == "general" { generalPage } else { agentsPage }
            }.formStyle(.grouped).controlSize(.small).scrollBounceBehavior(.basedOnSize) // no margins of our own: less than its own shows a scroll bar
            if page == "general" {
                // With no Dock icon and no app menu, this is a person's usual way to quit.
                HStack { VersionLabel(); Spacer(); Button("Quit mtats") { NSApp.terminate(nil) } }.controlSize(.small).padding(.horizontal, 30).padding(.top, -10).padding(.bottom, 20) // as far from the box as boxes are from each other
            }
        }.frame(width: 500).fixedSize(horizontal: false, vertical: true)
    }

    /// The person's own items, as wide as they are in the bar.
    private var preview: some View {
        let enabled = ordered.filter { settings.isEnabled(widgetID: $0.widget.id) }
        let inBar = BarLayout.groups(enabled.map(\.widget.id), compact: true).flatMap(\.ids), on = enabled.filter { inBar.contains($0.widget.id) }
        let compact = BarLayout.isCompact(asked: settings.compactMenuBar, notches: NSScreen.screens.map { $0.safeAreaInsets.top > 0 })
        return HStack {
            Text("Preview").font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: compact ? 3 : 12) {
                ForEach(on, id: \.widget.id) { PreviewLabel(state: $0) }
            }.frame(maxWidth: .infinity, alignment: .trailing).clipped()
        }
        .padding(.horizontal, 8).frame(height: 28)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: " + (on.isEmpty ? "nothing" : on.map(\.widget.displayName).joined(separator: ", ")))
    }

    @ViewBuilder private var menuBarPage: some View {
        Section {
            ForEach(Array(ordered.enumerated()), id: \.element.widget.id) { index, state in
                let id = state.widget.id
                WidgetRow(state: state, store: store, place: "\(index + 1) of \(store.states.count)", on: enabled(id),
                          look: Binding(get: { settings.look(widgetID: id) }, set: { settings.setLook($0, widgetID: id); onToggle() }),
                          move: { onMove(id, $0) })
                    .dropDestination(for: String.self) { dropped, _ in drop(dropped.first, on: id) }
            }
        }
        Section {
            Picker("Layout", selection: applied(\.compactMenuBar)) {
                Text("Automatic").tag(Bool?.none)
                Text("One item for each").tag(Bool?.some(false))
                Text("One item for all").tag(Bool?.some(true))
            }.help("Automatic: one item for all on a Mac whose only display has a notch, otherwise one for each.")
            LabeledContent("Refresh every") {
                Picker("Refresh every", selection: applied(\.refreshInterval)) {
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
        // macOS 15 has no Menu Bar page in System Settings and does not hide an app's items.
        if #available(macOS 26, *) {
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
    }

    private var agentsPage: some View {
        Section {
            Toggle(isOn: enabled("agents")) {
                Text("Show in the menu bar")
                Text("Your coding agents: how many are running, this week's usage and today's token score.")
            }
            Toggle(isOn: $dailySummary) {
                Text("Daily summary")
                Text(notificationsDenied ? "Off in macOS. Allow mtats under System Settings, Notifications."
                     : "A notification at 9:00: which projects used the most tokens yesterday.")
            }
            .task { if Bundle.main.bundleURL.pathExtension == "app" { notificationsDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied } }
        }
    }

    @ViewBuilder private var generalPage: some View {
        Section {
            Toggle("Launch at login", isOn: $settings.launchAtLoginEnabled)
            Toggle("Look up public IP", isOn: applied(\.publicIPLookupEnabled))
                .help("Asks an outside service when you open a panel, at most once in five minutes, never in Low Power Mode.")
            if let panelNote { Text(panelNote).font(.subheadline).foregroundStyle(.secondary) }
        }
        if let updateControls { Section { UpdatesSection(controls: updateControls) } }
    }

    /// A dragged row takes the place of the one it is dropped on, one step at a time.
    private func drop(_ id: String?, on target: String) -> Bool {
        let ids = ordered.map(\.widget.id)
        guard let id, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target), from != to else { return false }
        for _ in 0..<abs(to - from) { onMove(id, to > from ? 1 : -1) }
        return true
    }
}

/// One label as the menu bar draws it.
private struct PreviewLabel: View {
    let state: WidgetState
    var body: some View {
        let shown = state.label
        let label = WidgetLabel(icon: state.widget.icon, lines: shown.lines, severity: shown.severity, look: shown.look, loads: shown.loads, runsOut: shown.runsOut)
        Image(nsImage: NSImage(size: label.size, flipped: true) { _ in label.draw(at: .zero, scale: 2); return true })
    }
}

/// One widget: its place, its look and its switch.
private struct WidgetRow: View {
    let state: WidgetState
    let store: WidgetStore
    let place: String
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
                .accessibilityValue(place)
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
        Toggle("Automatically check for updates", isOn: $controls.automaticallyChecks)
        Toggle("Receive beta updates", isOn: $receivesBeta)
        HStack {
            UpdateRow(reminder: controls.reminder, show: controls.checkForUpdates)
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
