// SPDX-License-Identifier: MIT
import Foundation
import IOKit
import IOKit.ps

struct Battery: Equatable {
    var percent: Int
    var isCharging = false, isCharged = false, onAdapter = false
    /// Minutes to empty or to full; nil while macOS is still working it out.
    var minutes: Int?
    var health: String?
    var cycles: Int?
    var adapterWatts: Int?
}

enum PowerSources {
    /// nil on a Mac with no battery of its own.
    static func read() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        let descriptions = sources.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        return descriptions.lazy.compactMap { battery(from: $0, adapter: adapter, cycles: cycleCount()) }.first
    }

    static func battery(from source: [String: Any], adapter: [String: Any]?, cycles: Int?) -> Battery? {
        guard source[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let current = source[kIOPSCurrentCapacityKey] as? Int,
              let maximum = source[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { return nil }
        var battery = Battery(percent: min(max(current * 100 / maximum, 0), 100))
        battery.isCharging = source[kIOPSIsChargingKey] as? Bool ?? false
        battery.isCharged = source[kIOPSIsChargedKey] as? Bool ?? false
        battery.onAdapter = source[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        let minutes = source[battery.isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
        battery.minutes = minutes.flatMap { $0 > 0 ? $0 : nil }
        battery.health = source["BatteryHealth"] as? String
        battery.cycles = cycles
        battery.adapterWatts = adapter?[kIOPSPowerAdapterWattsKey] as? Int
        return battery
    }

    /// The one figure the power source list does not carry. An undocumented key: no row without it.
    private static func cycleCount() -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "CycleCount" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
    }
}

/// Calls `changed` on the main thread when macOS says that a power source changed. No timer.
final class PowerWatch {
    private let changed: () -> Void
    private var source: CFRunLoopSource?

    init(changed: @escaping () -> Void) {
        self.changed = changed
        source = IOPSNotificationCreateRunLoopSource({ context in
            Unmanaged<PowerWatch>.fromOpaque(context!).takeUnretainedValue().changed()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    deinit { if let source { CFRunLoopSourceInvalidate(source) } }
}
