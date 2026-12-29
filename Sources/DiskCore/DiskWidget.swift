// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit

public final class DiskWidget: MTatsWidget {
    public let id = "disk"
    public let displayName = "Disk"
    public let icon: String? = "internaldrive"
    private let gather: (@escaping ([Volume]) -> Void) -> Void
    private let counters: () -> [UInt64: DiskBytes]
    private var volumes: [Volume] = []
    private var askedAt: Date?
    private var isAsking = false
    private var previous: (counters: [UInt64: DiskBytes], at: Date)?
    private var rates: (read: Double, written: Double)?

    /// Space is asked off the main thread (ADR-0008): a volume that hangs holds up only the next answer.
    public convenience init() {
        let queue = DispatchQueue(label: "com.mtats.disk", qos: .utility)
        self.init(gather: { done in
            queue.async {
                let volumes = Disks.volumes()
                DispatchQueue.main.async { done(volumes) }
            }
        }, counters: Disks.counters)
    }
    init(gather: @escaping (@escaping ([Volume]) -> Void) -> Void, counters: @escaping () -> [UInt64: DiskBytes]) {
        (self.gather, self.counters) = (gather, counters)
    }

    /// Space once in 60 s and when a panel opens. Rates show only in the panel, so the counters are read only on
    /// ticks while it is open, and no baseline outlives it.
    public func sample(_ context: SampleContext) -> Reading? {
        if !isAsking, context.reason == .panelOpened || askedAt.map({ context.now.timeIntervalSince($0) >= 60 }) ?? true {
            (isAsking, askedAt) = (true, context.now)
            gather { [weak self] volumes in
                self?.volumes = volumes
                self?.isAsking = false
            }
        }
        if !context.panelOpen { (previous, rates) = (nil, nil) }
        else if context.reason == .tick {
            let current = counters()
            rates = previous.map { Disks.rates(previous: $0.counters, current: current, seconds: context.now.timeIntervalSince($0.at)) }
            previous = (current, context.now)
        }
        return Self.reading(volumes: volumes, rates: rates)
    }

    /// Decimal units, as Finder counts.
    static func size(_ bytes: Int64) -> String {
        let value = Double(bytes)
        if value >= 1e12 { return String(format: "%.2f TB", value / 1e12) }
        if value >= 1e9 { return String(format: value >= 100e9 ? "%.0f GB" : "%.1f GB", value / 1e9) }
        return String(format: "%.0f MB", value / 1e6)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond >= 1e9 { return String(format: "%.1f GB/s", bytesPerSecond / 1e9) }
        if bytesPerSecond >= 1e6 { return String(format: "%.1f MB/s", bytesPerSecond / 1e6) }
        return String(format: "%.0f KB/s", bytesPerSecond / 1e3)
    }

    /// The bar shows the start-up volume's free space: it keeps one width, and rates jump.
    static func reading(volumes: [Volume], rates: (read: Double, written: Double)?) -> Reading {
        let activity = [Row("Read", rates.map { rate($0.read) } ?? "—"), Row("Write", rates.map { rate($0.written) } ?? "—")]
        guard let first = volumes.first else { return Reading(lines: [Line("  — ")], rows: [Row("", "Waiting for data…")] + activity) }
        let free = Double(first.free) / Double(first.total)
        let space = volumes.flatMap { volume in
            [Row(volume.name, "\(size(volume.free)) free", fraction: 1 - Double(volume.free) / Double(volume.total)),
             Row("", "\(size(volume.total - volume.free)) used of \(size(volume.total))")]
        }
        return Reading(lines: [Line(size(first.free))], severity: free < 0.05 ? .critical : free < 0.1 ? .warning : .normal,
                       rows: space + activity)
    }
}
