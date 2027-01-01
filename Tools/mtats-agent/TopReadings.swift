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
    public var busiest: [AppUse] = []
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

    private func statistics<T>(_ info: inout T, _ read: (UnsafeMutablePointer<integer_t>, inout mach_msg_type_number_t) -> kern_return_t) -> Bool {
        var count = mach_msg_type_number_t(MemoryLayout<T>.size / MemoryLayout<integer_t>.size)
        return withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { read($0, &count) }
        } == KERN_SUCCESS
    }

    public mutating func sample(now: Date = Date()) {
        var load = host_cpu_load_info()
        if statistics(&load, { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &$1) }) {
            let (user, system, idle, nice) = load.cpu_ticks
            let busy = Double(user) + Double(system) + Double(nice), total = busy + Double(idle)
            if let last = ticks, total > last.total {
                let share = min(max((busy - last.busy) / (total - last.total), 0), 1)
                readings.cpu = share
                readings.history = Array((readings.history + [share]).suffix(8))
            }
            ticks = (busy, total)
        }
        var memory = vm_statistics64()
        if statistics(&memory, { host_statistics64(host, HOST_VM_INFO64, $0, &$1) }) {
            // Wired, active and compressed, as the app counts it.
            let pages = UInt64(memory.wire_count) + UInt64(memory.active_count) + UInt64(memory.compressor_page_count)
            readings.memoryUsed = pages * UInt64(vm_kernel_page_size)
        }
        // The figure asks the system what it could purge, which costs: twice a minute is enough.
        if now.timeIntervalSince(diskAt) >= 30 {
            diskAt = now
            let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]
            let values = try? URL(fileURLWithPath: "/System/Volumes/Data").resourceValues(forKeys: keys)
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
                if readings.busiest.isEmpty { readings.busiest = [AppUse("nothing")] }
            }
            apps = snapshot
        }
    }
}
