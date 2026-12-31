// SPDX-License-Identifier: MIT
// The plain words of the Memory panel, read only while it is open.
import Darwin
import Foundation
import MTatsPluginKit
import ProcessCore

struct MemoryDetails {
    /// The last level the system announced, nil when it has announced none.
    var pressure: DispatchSource.MemoryPressureEvent?
    var swapUsed, appMemory, cachedFiles: UInt64?

    static func words(pressure: DispatchSource.MemoryPressureEvent?) -> String {
        guard let pressure else { return "no warning since mtats opened" }
        if pressure.contains(.critical) { return "critical, the Mac is out of memory" }
        return pressure.contains(.warning) ? "high, apps may slow down" : "normal"
    }

    /// The system tells changes only. The subscription starts at the first call, needs no timer and lasts.
    static func pressureWatcher() -> () -> DispatchSource.MemoryPressureEvent? {
        var source: DispatchSourceMemoryPressure?
        var last: DispatchSource.MemoryPressureEvent?
        return {
            if source == nil {
                let new = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
                new.setEventHandler { [weak new] in if let new { last = new.data } }
                new.resume()
                source = new
            }
            return last
        }
    }

    private static func bytes(_ value: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory) }

    var rows: [Row] {
        let sizes = [("Swap used", swapUsed), ("App memory", appMemory), ("Cached files", cachedFiles)]
        return [Row("Memory pressure", Self.words(pressure: pressure))]
            + sizes.compactMap { label, value in value.map { Row(label, Self.bytes($0)) } }
    }

    static func appRows(_ apps: [AppUse]) -> [Row] {
        guard !apps.isEmpty else { return [Row("", "Looking for busy apps…")] }
        return [Row("", "Apps using the most memory")]
            + BusyApps.top(apps, by: \.memory).map { Row($0.name, bytes($0.memory)) }
            + [Row("", BusyApps.note)]
    }

    static func system(pressure: DispatchSource.MemoryPressureEvent?) -> MemoryDetails {
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.stride
        let swapUsed = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 ? swap.xsu_used : nil
        let memory = hostMemory()
        // Activity Monitor's two figures.
        return MemoryDetails(pressure: pressure, swapUsed: swapUsed,
                             appMemory: memory.map {
                                 (UInt64($0.stats.internal_page_count) - min(UInt64($0.stats.purgeable_count), UInt64($0.stats.internal_page_count))) * $0.pageSize
                             },
                             cachedFiles: memory.map { (UInt64($0.stats.external_page_count) + UInt64($0.stats.purgeable_count)) * $0.pageSize })
    }
}
