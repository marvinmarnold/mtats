// Sources/mtats/SettingsStore.swift
// SPDX-License-Identifier: MIT
import Foundation
import ServiceManagement

/// How a widget with a load stands in the menu bar.
public enum BarLook: String, CaseIterable { case text, bar, graph }

public final class SettingsStore: ObservableObject {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func isEnabled(widgetID: String) -> Bool {
        defaults.object(forKey: "widget.\(widgetID).enabled") as? Bool ?? !["disk", "battery", "agents"].contains(widgetID) // disk and battery came after 0.3; agents is added from Plugins
    }

    public func setEnabled(_ enabled: Bool, widgetID: String) {
        objectWillChange.send()
        if widgetID == "agents", isAdded(widgetID) { defaults.set(true, forKey: "agentsAdded") }
        defaults.set(enabled, forKey: "widget.\(widgetID).enabled")
    }

    /// Agents is in the list only once it was added; switching it off leaves it there.
    func isAdded(_ id: String) -> Bool { id != "agents" || defaults.object(forKey: "agentsAdded") as? Bool ?? isEnabled(widgetID: id) }

    func setAdded(_ added: Bool) {
        defaults.set(added, forKey: "agentsAdded")
        setEnabled(added, widgetID: "agents")
    }

    /// Agents was on by default until it became a plugin to add: an install from before keeps it. Asked once.
    func keepAgents(isNewInstall: Bool) {
        guard !defaults.bool(forKey: "agentsKept") else { return }
        if !isNewInstall, defaults.object(forKey: "widget.agents.enabled") == nil { defaults.set(true, forKey: "widget.agents.enabled") }
        defaults.set(true, forKey: "agentsKept")
    }

    /// Text when nothing is stored, as before there was a choice.
    public func look(widgetID: String) -> BarLook {
        defaults.string(forKey: "widget.\(widgetID).look").flatMap(BarLook.init) ?? .text
    }

    public func setLook(_ look: BarLook, widgetID: String) {
        objectWillChange.send()
        defaults.set(look.rawValue, forKey: "widget.\(widgetID).look")
    }

    /// In the person's order. A widget that was never put anywhere follows, in the order it came.
    func ordered<T>(_ widgets: [T], id: (T) -> String) -> [T] {
        let saved = defaults.stringArray(forKey: "widgetOrder") ?? []
        return widgets.enumerated().sorted {
            (saved.firstIndex(of: id($0.element)) ?? saved.count, $0.offset) < (saved.firstIndex(of: id($1.element)) ?? saved.count, $1.offset)
        }.map(\.element)
    }

    /// Swaps a widget with its neighbour, `step` being -1 or 1, and names the neighbour; nil at an end.
    func move(_ id: String, by step: Int, in ids: [String]) -> String? {
        var order = ordered(ids) { $0 }
        guard let from = order.firstIndex(of: id), order.indices.contains(from + step) else { return nil }
        let other = order[from + step]
        order.swapAt(from, from + step)
        objectWillChange.send()
        defaults.set(order, forKey: "widgetOrder")
        return other
    }

    /// The panel's folded sections, by widget id.
    var foldedSections: Set<String> {
        get { Set(defaults.stringArray(forKey: "panelFolded") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "panelFolded") }
    }

    public static let speeds: [TimeInterval] = [1, 2, 5]

    /// 2 when nothing is stored; a stored speed that is no longer offered reads as the next slower one.
    public var refreshInterval: TimeInterval {
        get { let value = defaults.double(forKey: "refreshInterval"); return value > 0 ? Self.speeds.first { value <= $0 } ?? 5 : 2 }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: "refreshInterval")
        }
    }

    /// Actually registers/unregisters with the system (ServiceManagement), not just a
    /// stored preference — spec §6 lists this as a real toggle, not a label.
    public var launchAtLoginEnabled: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                print("SettingsStore: launch-at-login change failed: \(error)")
            }
        }
    }

    public var publicIPLookupEnabled: Bool {
        get { defaults.object(forKey: "publicIPLookupEnabled") as? Bool ?? false }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: "publicIPLookupEnabled")
        }
    }

    /// One item for all (true), one for each (false), or no choice: `BarLayout.isCompact` then decides.
    /// Falls back to the key rc.1/rc.2 used.
    public var compactMenuBar: Bool? {
        get { (defaults.object(forKey: "compactMenuBar") ?? defaults.object(forKey: "combineMenuBarItems")) as? Bool }
        set {
            objectWillChange.send()
            defaults.removeObject(forKey: "combineMenuBarItems")
            defaults.set(newValue, forKey: "compactMenuBar")
        }
    }
}
