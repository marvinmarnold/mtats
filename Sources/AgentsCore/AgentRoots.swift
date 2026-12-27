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
    /// name and have not been tried against the real tools.
    public func tool(_ p: ProcessRecord, claudePIDs: Set<Int32>, source: ProcessSource) -> String? {
        if claudePIDs.contains(p.pid) { return source.path(p.pid).contains("claude") ? "claude" : nil }
        switch p.name {
        case "codex", "agy": return p.name == "agy" ? "antigravity" : "codex"
        default: return nil
        }
    }
}
