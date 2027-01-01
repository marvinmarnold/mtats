// SPDX-License-Identifier: MIT
// Which process is the root of an agent session.
import Foundation

public struct AgentRoots {
    private let claudeSessions, ownNames: URL
    public init(claudeSessions: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/sessions"),
                ownNames: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.config/mtats/agents")) {
        (self.claudeSessions, self.ownNames) = (claudeSessions, ownNames)
    }

    /// Other agent CLIs, by command name. Only a listed name counts: no guess from what a process looks like.
    private static let known: Set = ["aider", "amp", "copilot", "crush", "cursor-agent", "gemini", "goose", "opencode", "qwen"]
    /// For those whose script can be a file not named for the command.
    private static let packages = ["gemini": "/node_modules/@google/gemini-cli/", "qwen": "/node_modules/@qwen-code/qwen-code/",
                                   "copilot": "/node_modules/@github/copilot/", "cursor-agent": "/cursor-agent/versions/"]

    /// The known names and the person's own, one a line in `~/.config/mtats/agents`.
    private func allNames() -> Set<String> {
        let lines = (try? String(contentsOf: ownNames, encoding: .utf8))?.split(whereSeparator: \.isNewline) ?? []
        return Self.known.union(lines.map { $0.trimmingCharacters(in: .whitespaces) }).subtracting(["", "claude", "codex", "agy", "glm"])
    }

    /// Claude Code runs its own helpers from the same binary, so its path alone is not a session: a session is a
    /// pid with a file in `~/.claude/sessions`. Only the file names are read.
    public func claudePIDs() -> Set<Int32> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: claudeSessions.path)) ?? []
        return Set(names.compactMap { $0.hasSuffix(".json") ? Int32($0.dropLast(5)) : nil })
    }

    /// The tool whose session starts at this process, or nil. Codex and Antigravity are matched by executable
    /// name and have not been tried against the real tools. GLM runs as `node` with the script of its harness.
    /// Any other is one of `names`: its executable, or the script `node` or Python runs.
    public func tool(_ p: ProcessRecord, claudePIDs: Set<Int32>, source: ProcessSource, names: Set<String>? = nil) -> String? {
        if claudePIDs.contains(p.pid) { return source.path(p.pid).contains("claude") ? "claude" : nil }
        switch p.name {
        case "codex": return "codex"
        // One with no parent left is Antigravity's background server, which is not an agent.
        case "agy": return p.ppid == 1 ? nil : "antigravity"
        default: break
        }
        let names = names ?? Self.known
        guard p.name == "node" || p.name.lowercased().hasPrefix("python") else {
            // The kernel keeps 16 characters of a name. One with no parent left is a server, as above.
            return p.ppid == 1 ? nil : names.filter { $0.prefix(16) == p.name }.min()
        }
        guard let script = source.script(p.pid) else { return nil }
        if p.name == "node", script.hasSuffix("/node_modules/@deepseek-ai/dsh/lib/bin.js") { return "glm" }
        let file = (script as NSString).lastPathComponent
        return p.ppid == 1 ? nil : names.contains(file) ? file : Self.packages.first { script.contains($0.value) }?.key
    }

    /// The process each of this user's sessions starts at, and its tool. A tool that starts itself again is still
    /// one session.
    public func sessions(_ table: [ProcessRecord], claudePIDs: Set<Int32>, uid: UInt32, source: ProcessSource) -> [Int32: String] {
        var found: [Int32: String] = [:]
        let names = allNames()
        for p in table where p.uid == uid { found[p.pid] = tool(p, claudePIDs: claudePIDs, source: source, names: names) }
        let parent = Dictionary(table.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
        return found.filter { pid, tool in tool == "claude" || found[parent[pid] ?? 0] != tool }
    }
}
