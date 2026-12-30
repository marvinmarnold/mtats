// Sources/mtats/SettingsView.swift
// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import MTatsPluginKit

public struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var loader: PluginLoader
    let widgets: [MTatsWidget]
    let updateControls: UpdateControls?
    let onToggle: () -> Void
    var hasLoad: (String) -> Bool = { _ in false }
    var onMove: (String, Int) -> Void = { _, _ in }

    public var body: some View {
        Form {
            if let updateControls {
                UpdateRow(reminder: updateControls.reminder, show: updateControls.checkForUpdates)
            }
            ForEach(settings.ordered(widgets) { $0.id }, id: \.id) { widget in
                HStack(spacing: 4) {
                    Toggle(widget.displayName, isOn: Binding(
                        get: { settings.isEnabled(widgetID: widget.id) },
                        set: { settings.setEnabled($0, widgetID: widget.id); onToggle() }
                    ))
                    Spacer()
                    if hasLoad(widget.id) {
                        Picker("\(widget.displayName) in the menu bar", selection: Binding(
                            get: { settings.look(widgetID: widget.id) },
                            set: { settings.setLook($0, widgetID: widget.id); onToggle() }
                        )) {
                            ForEach(BarLook.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    ForEach([-1, 1], id: \.self) { step in
                        Button { onMove(widget.id, step) } label: { Image(systemName: step < 0 ? "chevron.up" : "chevron.down") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Move \(widget.displayName) \(step < 0 ? "up" : "down")")
                    }
                }.frame(height: 22)
            }
            Picker("Refresh every", selection: Binding(
                get: { settings.refreshInterval },
                set: { settings.refreshInterval = $0; onToggle() }
            )) {
                ForEach(SettingsStore.speeds, id: \.self) { Text("\(Int($0)) s").tag($0) }
            }.pickerStyle(.segmented)
            Toggle("Launch at login", isOn: Binding(
                get: { settings.launchAtLoginEnabled },
                set: { settings.launchAtLoginEnabled = $0 }
            ))
            Toggle("Look up public IP", isOn: Binding(
                get: { settings.publicIPLookupEnabled },
                set: { settings.publicIPLookupEnabled = $0; onToggle() }
            ))
            Text("Asks an outside service when you open any mtats panel, at most once in five minutes, never in Low Power Mode.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Menu bar", selection: Binding(
                get: { settings.compactMenuBar },
                set: { settings.compactMenuBar = $0; onToggle() }
            )) {
                Text("Automatic").tag(Bool?.none)
                Text("One item for each").tag(Bool?.some(false))
                Text("One item for all").tag(Bool?.some(true))
            }
            Text("Automatic: one item for all on a Mac whose only display has a notch, otherwise one for each.")
                .font(.caption).foregroundStyle(.secondary)
            // macOS 15 has no Menu Bar page in System Settings and does not hide an app's items.
            if #available(macOS 26, *) {
                Text("Nothing in the menu bar? Look in System Settings, Menu Bar. macOS may be hiding mtats, or the app that first started it, such as Terminal.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Menu Bar Settings…") {
                    // An address that System Settings does not know opens it at its first page.
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!)
                }
            }
            // spec §4.2: a plugin that was skipped has a visible reason.
            ForEach(loader.diagnosticMessages, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            if let updateControls {
                UpdatesSection(controls: updateControls)
            }
            // mtats is LSUIElement (no Dock icon, no app menu) — this is the only menu-bar
            // utility's usual way to quit that a user has, short of Activity Monitor.
            Button("Quit mtats") { NSApp.terminate(nil) }
        }.padding().frame(width: 360).fixedSize(horizontal: false, vertical: true) // captions wrap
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
