// SPDX-License-Identifier: MIT
import Darwin

struct CPUSnapshot: Equatable {
    let perCoreUsage: [Double]
    let totalUsage: Double
}

enum CPUCalculator {
    static func usage(previous: [host_cpu_load_info], current: [host_cpu_load_info]) -> CPUSnapshot {
        let perCore = zip(previous, current).map { before, now -> Double in
            let p = before.cpu_ticks, c = now.cpu_ticks
            let idle = delta(c.2, p.2)
            let total = delta(c.0, p.0) + delta(c.1, p.1) + idle + delta(c.3, p.3)
            return total == 0 ? 0.0 : Double(total - idle) / Double(total)
        }
        let total = perCore.isEmpty ? 0.0 : perCore.reduce(0, +) / Double(perCore.count)
        return CPUSnapshot(perCoreUsage: perCore, totalUsage: total)
    }

    /// Counters only ever increase in a healthy sample pair. A decrease means the counter
    /// reset (CPU went offline/online, overflow) — treat that tick's contribution as zero
    /// rather than letting it go negative (Review Focus: counters must never go negative).
    private static func delta(_ current: UInt32, _ previous: UInt32) -> UInt32 {
        current >= previous ? current - previous : 0
    }
}
