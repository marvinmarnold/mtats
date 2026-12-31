// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import ProcessCore

struct RAMSnapshot: Equatable {
    let wiredBytes: UInt64
    let activeBytes: UInt64
    let inactiveBytes: UInt64
    let compressedBytes: UInt64
    let freeBytes: UInt64
    let totalBytes: UInt64

    /// Approximates Activity Monitor's "Memory Used" (spec §5) rather than total - free:
    /// inactive/cached pages are reclaimable on demand, so counting them as "used" would read
    /// close to 100% on any Mac that's been running a while. Not an exact match — `active`
    /// still includes some file-backed pages Activity Monitor files under "Cached Files".
    var usedFraction: Double {
        guard totalBytes > 0 else { return 0.0 }
        let used = min(wiredBytes + activeBytes + compressedBytes, totalBytes)
        return Double(used) / Double(totalBytes)
    }
}

public final class RAMWidget: MTatsWidget {
    public let id = "ram"
    public let displayName = "Memory"
    public let icon: String? = "memorychip"
    private let read: () -> RAMSnapshot?

    /// The busiest apps while the panel is open, nil while it is closed.
    private let busy: (_ opened: Bool, _ open: Bool) -> [AppUse]?

    private let pressure: () -> DispatchSource.MemoryPressureEvent?

    public convenience init() {
        self.init(read: RAMWidget.systemMemory, busy: BusyApps.watcher(interval: false), pressure: MemoryDetails.pressureWatcher())
    }
    init(read: @escaping () -> RAMSnapshot?, busy: @escaping (Bool, Bool) -> [AppUse]? = { _, _ in nil },
         pressure: @escaping () -> DispatchSource.MemoryPressureEvent? = { nil }) {
        (self.read, self.busy, self.pressure) = (read, busy, pressure)
    }

    /// Every call measures, an opened panel's too: a figure of one instant needs no baseline.
    public func sample(_ context: SampleContext) -> Reading? {
        let apps = busy(context.reason == .panelOpened, context.panelOpen), memory = read(), level = pressure() // every call, so that the first one subscribes
        var reading = Self.reading(memory)
        if let apps, memory != nil { reading.rows.insert(contentsOf: MemoryDetails.system(pressure: level).rows + MemoryDetails.appRows(apps), at: min(1, reading.rows.count)) }
        return reading
    }

    static func snapshot(stats: vm_statistics64, pageSize: UInt64, totalPhysicalBytes: UInt64) -> RAMSnapshot {
        RAMSnapshot(
            wiredBytes: UInt64(stats.wire_count) * pageSize,
            activeBytes: UInt64(stats.active_count) * pageSize,
            inactiveBytes: UInt64(stats.inactive_count) * pageSize,
            compressedBytes: UInt64(stats.compressor_page_count) * pageSize,
            freeBytes: UInt64(stats.free_count) * pageSize,
            totalBytes: totalPhysicalBytes
        )
    }

    static func reading(_ memory: RAMSnapshot?) -> Reading {
        guard let memory else { return Reading(lines: [Line("  0%")], rows: [Row("", "Waiting for data…")]) }
        let used = memory.usedFraction
        let bytes = [("Wired", memory.wiredBytes), ("Active", memory.activeBytes), ("Inactive", memory.inactiveBytes),
                     ("Compressed", memory.compressedBytes), ("Free", memory.freeBytes)]
            .map { Row($0.0, ByteCountFormatter.string(fromByteCount: Int64($0.1), countStyle: .memory)) }
        return Reading(lines: [Line(String(format: "%3.0f%%", used * 100))], severity: Severity(fraction: used),
                       rows: [Row("Used", String(format: "%.0f%%", used * 100), fraction: used)] + bytes, load: used)
    }

    private static func systemMemory() -> RAMSnapshot? {
        guard let (stats, pageSize) = hostMemory() else { return nil }
        return snapshot(stats: stats, pageSize: pageSize, totalPhysicalBytes: ProcessInfo.processInfo.physicalMemory)
    }
}

/// The kernel's page counts and the size of a page.
func hostMemory() -> (stats: vm_statistics64, pageSize: UInt64)? {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
    let result = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    guard result == KERN_SUCCESS else { return nil }
    var pageSize: vm_size_t = 0
    host_page_size(mach_host_self(), &pageSize)
    return (stats, UInt64(pageSize))
}
