// SPDX-License-Identifier: MIT
// The sessions that stand now: how many processes each holds, and which of them used the most CPU.
import Foundation

public enum AgentState: Int, Sendable { case needsYou, working, running, idle }

public struct AgentSession: Equatable, Sendable {
    public var folder: String
    public var state: AgentState
    /// 0 for a session that Claude Code still lists with no process of its own.
    public var processes: Int
}

public struct AgentSummary: Equatable, Sendable {
    /// Those that need the person first.
    public var sessions: [AgentSession]
    /// The folder of the session that used the most CPU since the last count. No figure is kept.
    public var busiest: String?
    public var live: Int { sessions.filter { $0.processes > 0 }.count }
    public var processes: Int { sessions.reduce(0) { $0 + $1.processes } }
    /// Only a session with a live process: one that is gone must not keep the mark on.
    public var waiting: Int { sessions.filter { $0.state == .needsYou && $0.processes > 0 }.count }
}

public final class AgentCensus {
    private let source: ProcessSource
    private let roots: AgentRoots
    private let uid: UInt32
    /// CPU time of each session's tree at the last count, by process key.
    private var last: [String: Double] = [:]

    public init(source: ProcessSource = SystemProcesses(), roots: AgentRoots = AgentRoots(), uid: UInt32 = getuid()) {
        (self.source, self.roots, self.uid) = (source, roots, uid)
    }

    /// `listed` is what Claude Code last said, or nil when it cannot be asked: its sessions are then found by
    /// their files. The other tools are always found by their processes.
    public func count(listed: [ListedAgent]?) -> AgentSummary {
        let table = source.table()
        let current = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let claudePIDs = listed == nil ? roots.claudePIDs() : []
        var found: [Int32: String] = [:]
        for p in table where p.uid == uid {
            guard let tool = roots.tool(p, claudePIDs: claudePIDs, source: source), tool != "claude" || listed == nil else { continue }
            found[p.pid] = tool
        }
        // A tool that starts itself again is still one session.
        found = found.filter { pid, tool in tool == "claude" || found[current[pid]?.ppid ?? 0] != tool }
        var states: [Int32: (folder: String, state: AgentState)] = [:]
        for (pid, _) in found { states[pid] = (folderName(source.workingDirectory(pid)), .running) }
        var gone: [AgentSession] = []
        for agent in listed ?? [] {
            if let pid = agent.pid, current[pid]?.uid == uid { states[pid] = (folderName(agent.cwd), agent.agentState) }
            else if agent.agentState == .needsYou { gone.append(AgentSession(folder: folderName(agent.cwd), state: .needsYou, processes: 0)) }
        }

        // Each process belongs to the nearest session above it. A finished child's CPU time is in its parent's.
        var count: [Int32: Int] = [:], cpu: [Int32: Double] = [:]
        for p in table {
            var at = p.pid, hops = 0
            while at > 1, states[at] == nil, hops < 64 { at = current[at]?.ppid ?? 0; hops += 1 }
            guard states[at] != nil else { continue }
            count[at, default: 0] += 1
            if let use = source.usage(p.pid) { cpu[at, default: 0] += use.ownMs + use.childMs }
        }
        var next: [String: Double] = [:], busiest: (folder: String, rise: Double)?
        for (pid, session) in states {
            guard let key = current[pid]?.key, let total = cpu[pid] else { continue }
            next[key] = total
            let rise = total - (last[key] ?? total)
            if rise > busiest?.rise ?? 0 { busiest = (session.folder, rise) }
        }
        last = next
        let sessions = states.map { AgentSession(folder: $1.folder, state: $1.state, processes: count[$0] ?? 0) } + gone
        // Those with no process come last.
        func rank(_ s: AgentSession) -> Int { s.processes > 0 ? s.state.rawValue : AgentState.idle.rawValue + 1 }
        return AgentSummary(sessions: sessions.sorted {
            (rank($0), -$0.processes, $0.folder) < (rank($1), -$1.processes, $1.folder)
        }, busiest: busiest?.folder)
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
