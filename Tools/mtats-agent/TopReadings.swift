// SPDX-License-Identifier: MIT
// The Mac's figures of `mtats top`, by public calls. It links no widget core, so the helper stays on its own.
import AgentsCore
import Foundation

public struct TopReadings: Sendable {
    /// Shares are 0 to 1. Nil until it is known.
    public var cpu: Double?
    public var history: [Double] = []
    public var memoryUsed, memoryTotal, diskFree, diskTotal: UInt64?
    public var booted: Date?
    public var busiest: [AppUse] = [], biggest: [AppUse] = []
    public init() {}
}

public struct TopSampler {
    public private(set) var readings = TopReadings()
    private let host = mach_host_self(), source = SystemProcesses()
    private var ticks: (busy: Double, total: Double)?
    private var names: [String: String] = [:]
    private var apps: Snapshot?
    private var appsAt = Date.distantPast, diskAt = Date.distantPast

    public init() {
        readings.memoryTotal = ProcessInfo.processInfo.physicalMemory
        var boot = timeval(), size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 { readings.booted = Date(timeIntervalSince1970: Double(boot.tv_sec)) }
    }

    private func cpuTicks() -> (busy: Double, total: Double)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        let busy = Double(user) + Double(system) + Double(nice)
        return (busy, busy + Double(idle))
    }

    /// Wired, active and compressed, as the app counts it.
    private func memoryUsed() -> UInt64? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        return (UInt64(info.wire_count) + UInt64(info.active_count) + UInt64(info.compressor_page_count)) * UInt64(vm_kernel_page_size)
    }

    public mutating func sample(now: Date = Date()) {
        if let next = cpuTicks() {
            if let last = ticks, next.total > last.total {
                let share = min(max((next.busy - last.busy) / (next.total - last.total), 0), 1)
                readings.cpu = share
                readings.history = Array((readings.history + [share]).suffix(16))
            }
            ticks = next
        }
        readings.memoryUsed = memoryUsed()
        // The figure asks the system what it could purge, which costs: twice a minute is enough.
        if now.timeIntervalSince(diskAt) >= 30 {
            diskAt = now
            let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]
            var root = URL(fileURLWithPath: "/System/Volumes/Data")
            root.removeAllCachedResourceValues()
            let values = try? root.resourceValues(forKeys: keys)
            // The first figure is 0 where the service that knows it is not there.
            let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
            readings.diskFree = important > 0 ? UInt64(important) : values?.volumeAvailableCapacity.map { UInt64(max($0, 0)) }
            readings.diskTotal = values?.volumeTotalCapacity.map { UInt64(max($0, 0)) }
        }
        // Reading every process is the dear part. The second look comes soon, so that a CPU figure shows early.
        if now.timeIntervalSince(appsAt) >= (readings.busiest.isEmpty ? 0.4 : 6) {
            appsAt = now
            let snapshot = BusyApps.snapshot(source, user: getuid(), nowMs: Double(DispatchTime.now().uptimeNanoseconds) / 1e6, names: &names)
            if let apps {
                let all = BusyApps.apps(from: apps, to: snapshot).filter { $0.name != "mtats-agent" }
                readings.busiest = BusyApps.top(all, by: \.cpu, count: 2).filter { $0.cpu >= 1 }
                readings.biggest = BusyApps.top(all, by: \.memory, count: 2)
                if readings.busiest.isEmpty { readings.busiest = [AppUse("nothing")] }
            }
            apps = snapshot
        }
    }
}
