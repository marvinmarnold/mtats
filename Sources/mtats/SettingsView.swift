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
    @AppStorage("agentsDailySummary") private var dailySummary = true // DailySummary reads it

    /// A setting that the items have to hear of.
    private func applied<Value>(_ key: ReferenceWritableKeyPath<SettingsStore, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: key] }, set: { settings[keyPath: key] = $0; onToggle() })
    }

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
            Picker("Refresh every", selection: applied(\.refreshInterval)) {
                ForEach(SettingsStore.speeds, id: \.self) { Text("\(Int($0)) s").tag($0) }
            }.pickerStyle(.segmented)
            Toggle("Daily agent summary", isOn: $dailySummary).help("A notification at 9:00: which projects used the most tokens yesterday.")
            Toggle("Launch at login", isOn: $settings.launchAtLoginEnabled)
            Toggle("Look up public IP", isOn: applied(\.publicIPLookupEnabled))
            Text("Asks an outside service when you open any mtats panel, at most once in five minutes, never in Low Power Mode.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Menu bar", selection: applied(\.compactMenuBar)) {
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
            // With no Dock icon and no app menu, this is a person's usual way to quit.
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
        Toggle("Automatically check for updates", isOn: $controls.automaticallyChecks)
        Toggle("Receive beta updates", isOn: $receivesBeta)
        let info = Bundle.main.infoDictionary
        Text("Version \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
            .foregroundStyle(.secondary)
    }
}
