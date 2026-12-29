// SPDX-License-Identifier: MIT
// Which process is the root of an agent session.
import Foundation

public struct AgentRoots {
    private let claudeSessions: URL
    public init(claudeSessions: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/sessions")) {
        self.claudeSessions = claudeSessions
    }

    /// Claude Code runs its own helpers from the same binary, so its path alone is not a session: a session is a
    /// pid with a file in `~/.claude/sessions`. Only the file names are read.
    public func claudePIDs() -> Set<Int32> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: claudeSessions.path)) ?? []
        return Set(names.compactMap { $0.hasSuffix(".json") ? Int32($0.dropLast(5)) : nil })
    }

    /// The tool whose session starts at this process, or nil. Codex and Antigravity are matched by executable
    /// name and have not been tried against the real tools. GLM runs as `node` with the script of its harness.
    public func tool(_ p: ProcessRecord, claudePIDs: Set<Int32>, source: ProcessSource) -> String? {
        if claudePIDs.contains(p.pid) { return source.path(p.pid).contains("claude") ? "claude" : nil }
        switch p.name {
        case "codex": return "codex"
        // One with no parent left is Antigravity's background server, which is not an agent.
        case "agy": return p.ppid == 1 ? nil : "antigravity"
        case "node": return source.script(p.pid)?.hasSuffix("/node_modules/@deepseek-ai/dsh/lib/bin.js") == true ? "glm" : nil
        default: return nil
        }
    }

    /// The process each of this user's sessions starts at, and its tool. A tool that starts itself again is still
    /// one session.
    public func sessions(_ table: [ProcessRecord], claudePIDs: Set<Int32>, uid: UInt32, source: ProcessSource) -> [Int32: String] {
        var found: [Int32: String] = [:]
        for p in table where p.uid == uid { found[p.pid] = tool(p, claudePIDs: claudePIDs, source: source) }
        let parent = Dictionary(table.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
        return found.filter { pid, tool in tool == "claude" || found[parent[pid] ?? 0] != tool }
    }
}
