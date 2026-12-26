// SPDX-License-Identifier: MIT
import Foundation
import IOKit
import MTatsPluginKit

public final class GPUWidget: MTatsWidget {
    public let id = "gpu"
    public let displayName = "GPU"
    public let icon: String? = "mtats.gpu"
    private let read: () -> Double?

    public convenience init() { self.init(read: GPUWidget.readUtilization) }
    init(read: @escaping () -> Double?) { self.read = read }

    public func sample(_ context: SampleContext) -> Reading? { Self.reading(utilization: read()) }

    static func utilization(fromPerformanceStatistics dict: [String: Any]) -> Double? {
        guard let raw = dict["Device Utilization %"] else { return nil }
        guard let number = raw as? NSNumber else { return nil }
        return min(max(number.doubleValue / 100.0, 0.0), 1.0)
    }

    static func reading(utilization: Double?) -> Reading {
        // nil means "not reported": never show a fabricated number.
        guard let utilization else {
            return Reading(lines: [Line("  — ")], rows: [
                Row("", "Not reported on this Mac."),
                Row("", "macOS did not expose GPU counters here. This is common inside virtual machines, which use a virtual GPU. It can also happen after a macOS update changes the counter name."),
            ])
        }
        return Reading(lines: [Line(String(format: "%3.0f%%", utilization * 100))],
                       rows: [Row("Utilization", String(format: "%.0f%%", utilization * 100))], load: utilization)
    }

    /// Returns nil (never crashes) if no matching accelerator service or no usable key is
    /// found — Review Focus: this is the widget most likely to break across macOS versions.
    private static func readUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOAccelerator")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
            guard let props = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else { continue }
            if let value = utilization(fromPerformanceStatistics: props) {
                return value
            }
        }
        return nil
    }
}
