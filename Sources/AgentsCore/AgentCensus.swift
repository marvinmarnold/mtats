// SPDX-License-Identifier: MIT
// The list that stands now, and which of its agents used the most CPU.
import Foundation

public struct AgentSummary: Equatable, Sendable {
    public var agents: [AgentEntry]
    /// The name of the agent that used the most CPU since the last count. No figure is kept.
    public var busiest: String?
}

public final class AgentCensus {
    private let source: ProcessSource
    private let roots: AgentRoots
    private let uid: UInt32
    private let agy: (Int32) -> AgyState?
    private let subtasks: (String) -> Int
    /// CPU time of each session's tree at the last count, by process key.
    private var last: [String: Double] = [:]

    public init(source: ProcessSource = SystemProcesses(), roots: AgentRoots = AgentRoots(), uid: UInt32 = getuid(),
                agy: @escaping (Int32) -> AgyState? = { AgyState.read(folder: WeeklyLimit.folder, pid: $0) },
                subtasks: @escaping (String) -> Int = { Subtasks.count(session: $0) }) {
        (self.source, self.roots, self.uid, self.agy, self.subtasks) = (source, roots, uid, agy, subtasks)
    }

    public func count(listed: [ListedAgent]?) -> AgentSummary {
        let table = source.table()
        let current = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let agents = AgentList.make(listed: listed, table: table, source: source, roots: roots, uid: uid, agy: agy, subtasks: subtasks)
        let names = Dictionary(agents.compactMap { a in a.pid.map { ($0, a.name) } }, uniquingKeysWith: { a, _ in a })

        // Each process belongs to the nearest session above it. A finished child's CPU time is in its parent's.
        var cpu: [Int32: Double] = [:]
        for p in table {
            var at = p.pid, hops = 0
            while at > 1, names[at] == nil, hops < 64 { at = current[at]?.ppid ?? 0; hops += 1 }
            guard names[at] != nil, let use = source.usage(p.pid) else { continue }
            cpu[at, default: 0] += use.ownMs + use.childMs
        }
        var next: [String: Double] = [:], busiest: (name: String, rise: Double)?
        for (pid, name) in names {
            guard let key = current[pid]?.key, let total = cpu[pid] else { continue }
            next[key] = total
            let rise = total - (last[key] ?? total)
            if rise > busiest?.rise ?? 0 { busiest = (name, rise) }
        }
        last = next
        return AgentSummary(agents: agents, busiest: busiest?.name)
    }
}

/// A session is shown by its folder's name, never by its path: short, and with nothing that draws no glyph.
public func folderName(_ path: String?, home: String = NSHomeDirectory()) -> String {
    func trimmed(_ p: String) -> String {
        var p = p
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }
    guard let path, !path.isEmpty else { return "?" }
    if trimmed(path) == trimmed(home) { return "~" }
    let shown = (trimmed(path) as NSString).lastPathComponent.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
    return shown.isEmpty ? "?" : String(String(String.UnicodeScalarView(shown)).prefix(40))
}
