// Sources/mtats/SettingsStore.swift
// SPDX-License-Identifier: MIT
import Foundation
import ServiceManagement

public final class SettingsStore: ObservableObject {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func isEnabled(widgetID: String) -> Bool {
        defaults.object(forKey: "widget.\(widgetID).enabled") as? Bool ?? !["disk", "battery"].contains(widgetID) // added after 0.3: nobody's bar changes by itself
    }

    public func setEnabled(_ enabled: Bool, widgetID: String) {
        objectWillChange.send()
        defaults.set(enabled, forKey: "widget.\(widgetID).enabled")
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
