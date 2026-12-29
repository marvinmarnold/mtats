// SPDX-License-Identifier: MIT
// The plain words of the CPU panel, read only while it is open.
import Darwin
import Foundation
import MTatsPluginKit
import ProcessCore

struct CPUDetails {
    var thermal: ProcessInfo.ThermalState
    var load: [Double]
    var uptime: TimeInterval
    /// The core groups in the order of the processors, empty on a Mac with one kind of core.
    var groups: [(name: String, cores: Int)]

    static func words(_ thermal: ProcessInfo.ThermalState) -> String {
        switch thermal {
        case .nominal: return "normal"
        case .fair: return "fair, warmer than usual"
        case .serious: return "high, the Mac is slowing down"
        case .critical: return "critical, slowing down a lot"
        @unknown default: return "unknown"
        }
    }

    static func uptimeWords(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds)) / 60, hours = minutes / 60, days = hours / 24
        if days > 0 { return "\(days) d \(hours % 24) h" }
        return hours > 0 ? "\(hours) h \(minutes % 60) min" : "\(minutes) min"
    }

    func rows(previous: [host_cpu_load_info], current: [host_cpu_load_info]) -> [Row] {
        // Ticks in the order user, system, idle, nice; a counter that went back counts for nothing.
        var user = 0.0, system = 0.0, all = 0.0
        for (before, now) in zip(previous, current) {
            let b = before.cpu_ticks, n = now.cpu_ticks
            let d = [(n.0, b.0), (n.1, b.1), (n.2, b.2), (n.3, b.3)].map { $0.0 >= $0.1 ? Double($0.0 - $0.1) : 0 }
            (user, system, all) = (user + d[0] + d[3], system + d[1], all + d[0] + d[1] + d[2] + d[3])
        }
        func share(_ part: Double) -> String { String(format: "%.0f%%", all > 0 ? part / all * 100 : 0) }
        var rows = [Row("Thermal state", Self.words(thermal)),
                    Row("Apps", share(user)), Row("System", share(system))]
        if load.count == 3 { rows.append(Row("Load average", String(format: "%.2f  %.2f  %.2f", load[0], load[1], load[2]))) }
        rows.append(Row("Uptime", Self.uptimeWords(uptime)))
        let cores = CPUCalculator.usage(previous: previous, current: current).perCoreUsage
        var first = 0
        for group in groups where group.cores > 0 && first + group.cores <= cores.count {
            let used = cores[first..<first + group.cores].reduce(0, +) / Double(group.cores)
            rows.append(Row("\(group.name) cores (\(group.cores))", String(format: "%.0f%%", used * 100), fraction: used))
            first += group.cores
        }
        return rows
    }

    static func appRows(_ apps: [AppUse]) -> [Row] {
        guard !apps.isEmpty else { return [Row("", "Looking for busy apps…")] }
        return [Row("", "Busiest apps, in percent of one core")]
            + BusyApps.top(apps, by: \.cpu).map { Row($0.name, String(format: "%.0f%%", $0.cpu)) }
            + [Row("", BusyApps.note)]
    }

    static func system() -> CPUDetails {
        var load = [Double](repeating: 0, count: 3)
        if getloadavg(&load, 3) != 3 { load = [] }
        var booted = timeval()
        var size = MemoryLayout<timeval>.stride
        let uptime = sysctlbyname("kern.boottime", &booted, &size, nil, 0) == 0
            ? Date().timeIntervalSince1970 - Double(booted.tv_sec) : ProcessInfo.processInfo.systemUptime
        func count(_ name: String) -> Int {
            var value: Int32 = 0
            var size = MemoryLayout<Int32>.stride
            return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : 0
        }
        // Level 1 is the efficiency cores, and on Apple silicon their processors come first.
        let groups = count("hw.nperflevels") == 2 ? [("Efficiency", count("hw.perflevel1.logicalcpu")),
                                                     ("Performance", count("hw.perflevel0.logicalcpu"))] : []
        return CPUDetails(thermal: ProcessInfo.processInfo.thermalState, load: load, uptime: uptime, groups: groups)
    }
}
