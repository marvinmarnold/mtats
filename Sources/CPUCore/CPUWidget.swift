// SPDX-License-Identifier: MIT
import Darwin
import MTatsPluginKit

public final class CPUWidget: MTatsWidget {
    public let id = "cpu"
    public let displayName = "CPU"
    public let icon: String? = "cpu"
    private let read: () -> [host_cpu_load_info]?
    private var previous: [host_cpu_load_info]?

    public convenience init() { self.init(read: CPUWidget.processorLoads) }
    init(read: @escaping () -> [host_cpu_load_info]?) { self.read = read }

    /// An opened panel leaves the baseline alone, so that a short interval never becomes a figure.
    public func sample(_ context: SampleContext) -> Reading? {
        guard context.reason == .tick, let current = read() else { return nil }
        defer { previous = current }
        return Self.reading(previous: previous, current: current)
    }

    static func reading(previous: [host_cpu_load_info]?, current: [host_cpu_load_info]) -> Reading {
        func percent(_ fraction: Double) -> String { String(format: "%3.0f%%", fraction * 100) }
        guard let previous else { return Reading(lines: [Line(percent(0))], rows: [Row("", "Waiting for data…")]) }
        let usage = CPUCalculator.usage(previous: previous, current: current)
        let total = usage.totalUsage
        let cores = usage.perCoreUsage.enumerated().map { Row("Core \($0.offset + 1)", percent($0.element), fraction: $0.element) }
        return Reading(lines: [Line(percent(total))], severity: Severity(fraction: total),
                       rows: [Row("Total", String(format: "%.0f%%", total * 100))] + cores, load: total)
    }

    private static func processorLoads() -> [host_cpu_load_info]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t!
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        // Each entry has the layout of host_cpu_load_info: one counter for each CPU state.
        return info.withMemoryRebound(to: host_cpu_load_info.self, capacity: Int(cpuCount)) {
            Array(UnsafeBufferPointer(start: $0, count: Int(cpuCount)))
        }
    }
}
