// SPDX-License-Identifier: MIT
import Foundation
import IOKit

struct Volume: Equatable { let name: String; let free, total: Int64 }
struct DiskBytes: Equatable { let read, written: UInt64 }

enum Disks {
    /// The start-up volume and what is mounted under /Volumes. A network volume is never touched: the mount
    /// table is read without waiting, and only local mounts are asked for anything.
    static func volumes() -> [Volume] {
        var table: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&table, MNT_NOWAIT)
        defer { free(table) }
        guard let table, count > 0 else { return [] }
        return (0..<Int(count)).compactMap { index in
            var mount = table[index]
            let path = withUnsafeBytes(of: &mount.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let flags = Int32(bitPattern: mount.f_flags)
            guard flags & MNT_LOCAL != 0, path == "/" || (path.hasPrefix("/Volumes/") && flags & MNT_DONTBROWSE == 0) else { return nil }
            return volume(at: URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    private static func volume(at url: URL) -> Volume? {
        guard let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey,
                                                             .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity, total > 0 else { return nil }
        // Finder's figure counts purgeable space. Volumes that are not APFS answer 0 to it.
        let important = values.volumeAvailableCapacityForImportantUsage ?? 0
        return Volume(name: values.volumeName ?? url.lastPathComponent,
                      free: important > 0 ? important : Int64(values.volumeAvailableCapacity ?? 0), total: Int64(total))
    }

    /// Bytes since each block storage driver appeared, by its registry id.
    static func counters() -> [UInt64: DiskBytes] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var result: [UInt64: DiskBytes] = [:]
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS,
                  let statistics = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let read = statistics["Bytes (Read)"] as? NSNumber, let written = statistics["Bytes (Write)"] as? NSNumber else { continue }
            result[id] = DiskBytes(read: read.uint64Value, written: written.uint64Value)
        }
        return result
    }

    /// Bytes a second over all drivers. A driver that is new or gone, and a counter that went back, add nothing.
    static func rates(previous: [UInt64: DiskBytes], current: [UInt64: DiskBytes], seconds: TimeInterval) -> (read: Double, written: Double) {
        guard seconds > 0 else { return (0, 0) }
        var read = 0.0, written = 0.0
        for (id, now) in current {
            guard let before = previous[id] else { continue }
            if now.read >= before.read { read += Double(now.read - before.read) }
            if now.written >= before.written { written += Double(now.written - before.written) }
        }
        return (read / seconds, written / seconds)
    }
}
