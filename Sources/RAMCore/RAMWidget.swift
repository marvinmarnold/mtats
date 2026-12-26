// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit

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

    public convenience init() { self.init(read: RAMWidget.systemMemory) }
    init(read: @escaping () -> RAMSnapshot?) { self.read = read }

    /// Every call measures, an opened panel's too: a figure of one instant needs no baseline.
    public func sample(_ context: SampleContext) -> Reading? { Self.reading(read()) }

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
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        return snapshot(stats: stats, pageSize: UInt64(pageSize), totalPhysicalBytes: ProcessInfo.processInfo.physicalMemory)
    }
}
