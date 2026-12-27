// SPDX-License-Identifier: MIT
// CPU, memory and processes for each agent session. Counting live processes only misses almost all short ones;
// the kernel adds a finished child's CPU time to the parent that waited for it, so both are counted.
import Foundation

public struct SessionLoad: Codable, Equatable, Sendable {
    public var key, tool: String
    public var sessionID: String?
    public var folder: String
    /// Seconds since 1970.
    public var startedAt, lastSeen: Double
    /// Since the session started, as far as the kernel still knows.
    public var cpuMs: Double
    /// Share of the whole Mac since the last sample. Nil on the first.
    public var cpuPercent: Double?
    public var footprint, peakFootprint: UInt64
    public var processes, peakProcesses: Int
    public var ended: Bool
}

public struct AgentSnapshot: Codable, Equatable, Sendable {
    public var sessions: [SessionLoad]
    /// CPU time of this user's processes that are in no session, since the last sample.
    public var notAttributedMs: Double
}

public final class AgentTracker {
    public typealias RootFinder = (_ table: [ProcessRecord]) -> [Int32: String]
    private let source: ProcessSource
    private let findRoots: RootFinder
    private let cores: Double
    private let uid: UInt32?
    private var last: [Int32: ProcessRecord] = [:]
    private var usage: [Int32: ProcessUsage] = [:]
    private var rootOf: [Int32: Int32] = [:]
    private var sessions: [Int32: SessionLoad] = [:]
    private var parentOfRoot: [Int32: Int32] = [:]
    private var others: [Int32: Double] = [:]
    private var lastAt: Date?
    /// The session id each session's status line reported, by process key.
    public var sessionIDs: () -> [String: String] = { [:] }

    public init(source: ProcessSource, cores: Int = ProcessInfo.processInfo.activeProcessorCount, uid: UInt32? = nil, roots: @escaping RootFinder) {
        (self.source, self.findRoots, self.cores, self.uid) = (source, roots, Double(cores), uid)
    }

    public convenience init(roots: AgentRoots = AgentRoots()) {
        let source = SystemProcesses()
        let me = getuid()
        self.init(source: source, uid: me) { table in
            let claude = roots.claudePIDs()
            var found: [Int32: String] = [:]
            for p in table where p.uid == me { found[p.pid] = roots.tool(p, claudePIDs: claude, source: source) }
            // A tool that starts itself again is still one session.
            let parent = Dictionary(table.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
            return found.filter { pid, tool in tool == "claude" || found[parent[pid] ?? 0] != tool }
        }
    }

    public func sample(now: Date = Date()) -> AgentSnapshot {
        let table = source.table()
        let current = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let gone = last.filter { current[$0.key]?.start != $0.value.start }
        for pid in gone.keys where current[pid] != nil { others[pid] = nil } // a reused pid; its old figures are still taken off below
        let roots = findRoots(table)

        // Each process belongs to the nearest root above it. One whose parent has left keeps its session.
        var assigned: [Int32: Int32] = [:]
        for p in table {
            var at = p.pid, hops = 0
            while at > 1, roots[at] == nil, hops < 64 { at = current[at]?.ppid ?? 0; hops += 1 }
            if roots[at] != nil { assigned[p.pid] = at } else if gone[p.pid] == nil, let r = rootOf[p.pid], roots[r] != nil { assigned[p.pid] = r }
        }

        let watched = Set(parentOfRoot.values).union(roots.keys.compactMap { current[$0]?.ppid })
        var next: [Int32: ProcessUsage] = [:]
        var ownRise: [Int32: Double] = [:], childRise: [Int32: Double] = [:]
        for p in table where assigned[p.pid] != nil || watched.contains(p.pid) {
            let before = gone[p.pid] == nil ? usage[p.pid] : nil
            guard let u = source.usage(p.pid) ?? before else { continue }
            next[p.pid] = u
            // A new member brings everything it has done. A watched parent outside a session is only a baseline.
            let base = before ?? (assigned[p.pid] != nil ? ProcessUsage(ownMs: 0) : u)
            ownRise[p.pid] = max(0, u.ownMs - base.ownMs)
            childRise[p.pid] = u.childMs - base.childMs
        }

        // What a finished process had when last seen is now inside its nearest living ancestor's child time:
        // take it off there, or it counts twice.
        var endedUnder: [Int32: [Int32]] = [:]
        for (pid, u) in usage where next[pid] == nil || gone[pid] != nil {
            guard rootOf[pid] != nil else { continue }
            var at = last[pid]?.ppid ?? 1, hops = 0
            while at > 1, next[at] == nil || gone[at] != nil, hops < 64 { at = last[at]?.ppid ?? 1; hops += 1 }
            guard at > 1 else { continue }
            childRise[at, default: 0] -= u.ownMs + u.childMs
            if sessions[pid] != nil { endedUnder[at, default: []].append(pid) }
        }

        var cpu: [Int32: Double] = [:], memory: [Int32: UInt64] = [:], count: [Int32: Int] = [:]
        for (pid, root) in assigned {
            cpu[root, default: 0] += (ownRise[pid] ?? 0) + max(0, childRise[pid] ?? 0)
            memory[root, default: 0] += next[pid]?.footprint ?? 0
            count[root, default: 0] += 1
        }
        // A session that exits takes its last interval with it. Its parent, if alive, holds that part.
        for (parent, dead) in endedUnder where dead.count == 1 && assigned[parent] == nil {
            cpu[dead[0], default: 0] += max(0, childRise[parent] ?? 0)
        }

        let at = now.timeIntervalSince1970
        let span = lastAt.map { now.timeIntervalSince($0) * 1000 * cores }
        func percent(_ ms: Double) -> Double? { span.flatMap { $0 > 0 ? ms / $0 * 100 : nil } }
        var out: [SessionLoad] = []
        for (pid, var s) in sessions where roots[pid] == nil || gone[pid] != nil {
            s.cpuMs += cpu[pid] ?? 0
            (s.cpuPercent, s.footprint, s.processes, s.lastSeen, s.ended) = (percent(cpu[pid] ?? 0), 0, 0, at, true)
            out.append(s)
            sessions[pid] = nil
            parentOfRoot[pid] = nil
        }
        let ids = sessionIDs()
        for (pid, tool) in roots {
            guard let p = current[pid] else { continue }
            let isNew = sessions[pid] == nil
            var s = sessions[pid] ?? SessionLoad(
                key: p.key, tool: tool, folder: folderName(source.workingDirectory(pid)), startedAt: Double(p.start) / 1e6,
                lastSeen: at, cpuMs: 0, footprint: 0, peakFootprint: 0, processes: 0, peakProcesses: 0, ended: false)
            s.cpuMs += cpu[pid] ?? 0
            s.cpuPercent = isNew ? nil : percent(cpu[pid] ?? 0)
            (s.footprint, s.processes, s.lastSeen) = (memory[pid] ?? 0, count[pid] ?? 0, at)
            s.peakFootprint = max(s.peakFootprint, s.footprint)
            s.peakProcesses = max(s.peakProcesses, s.processes)
            s.sessionID = ids[s.key] ?? s.sessionID
            sessions[pid] = s
            parentOfRoot[pid] = p.ppid
            out.append(s)
        }

        var other = 0.0
        if let uid {
            var seen: [Int32: Double] = [:]
            for p in table where p.uid == uid && assigned[p.pid] == nil {
                guard let u = next[p.pid] ?? source.usage(p.pid) else { continue }
                seen[p.pid] = u.ownMs
                if lastAt != nil { other += max(0, u.ownMs - (others[p.pid] ?? 0)) }
            }
            others = seen
        }
        (usage, last, rootOf, lastAt) = (next, current, assigned, now)
        return AgentSnapshot(sessions: out.sorted { $0.cpuMs > $1.cpuMs }, notAttributedMs: other)
    }
}

/// A session is shown by its folder's name, never by its path.
public func folderName(_ path: String?) -> String {
    guard let path, !path.isEmpty else { return "?" }
    return path == NSHomeDirectory() ? "~" : (path as NSString).lastPathComponent
}
