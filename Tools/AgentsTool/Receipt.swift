// SPDX-License-Identifier: MIT
// One receipt for each session: what it cost this Mac and the weekly limit.
import Foundation

public struct Receipt: Equatable, Sendable {
    public var key, tool, folder: String
    public var ended: Bool
    public var duration: Double
    /// Nil when nothing sampled the session: not known.
    public var cpuMs: Double?
    public var peakFootprint: UInt64?
    public var processes, subtasks: Int?
    public var limitPoints: Double?
    public var limitUnsplit: Bool

    public var text: String {
        var parts = ["\(folder) (\(tool), \(ended ? "ended" : "running"))", "ran \(Self.time(duration))"]
        parts.append("CPU " + (cpuMs.map { Self.time($0 / 1000) } ?? "not known"))
        parts.append("peak memory " + (peakFootprint.map(Self.bytes) ?? "not known"))
        parts.append("processes " + (processes.map(String.init) ?? "not known"))
        parts.append("subtasks " + (subtasks.map(String.init) ?? "not known"))
        let limit = if let limitPoints {
            String(format: "up to %.1f points", limitPoints) + (limitUnsplit ? " (and a part under 1 point not split yet)" : "")
        } else {
            limitUnsplit ? "not known (under 1 point so far)" : "not known"
        }
        parts.append("weekly limit " + limit)
        return parts.joined(separator: " | ")
    }

    public static func time(_ s: Double) -> String {
        if s < 60 { return String(format: "%.1f s", s) }
        let m = Int(s) / 60
        return m < 60 ? "\(m) min \(Int(s) % 60) s" : "\(m / 60) h \(m % 60) min"
    }

    public static func bytes(_ b: UInt64) -> String {
        b < 1 << 30 ? "\(b >> 20) MB" : String(format: "%.1f GB", Double(b) / Double(1 << 30))
    }
}

public enum ReceiptBuilder {
    public static func receipts(load: [String: SessionLoad], files: [SessionFile], readings: [UsageReading],
                                shares: LimitShares) -> [Receipt] {
        let spoken = Dictionary(grouping: readings.filter { $0.unmetered != true }, by: \.owner)
        return Set(load.keys).union(spoken.keys).map { key -> Receipt in
            let l = load[key]
            let said = spoken[key] ?? []
            let file = files.filter { $0.reading.owner == key }.max { $0.reading.at < $1.reading.at }
            let times = said.map(\.at)
            return Receipt(
                key: key, tool: l?.tool ?? file?.tool ?? "claude", folder: l?.folder ?? file?.folder ?? "?",
                ended: l?.ended ?? false,
                duration: l.map { $0.lastSeen - $0.startedAt } ?? ((times.max() ?? 0) - (times.min() ?? 0)),
                cpuMs: l?.cpuMs, peakFootprint: l?.peakFootprint, processes: l?.peakProcesses, subtasks: file?.subtasks,
                limitPoints: shares.points[key], limitUnsplit: shares.unsplit.contains(key))
        }.sorted { ($0.cpuMs ?? 0, $0.key) > ($1.cpuMs ?? 0, $1.key) }
    }
}
