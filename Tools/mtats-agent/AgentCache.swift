// SPDX-License-Identifier: MIT
// The list of sessions, shared by every bar on this Mac: one file, rebuilt at most every 5 s by one process.
// Sources: `claude agents --json` (documented), the process table, what an Antigravity status line told us, and
// the `subagents/*.meta.json` files Claude Code keeps (not documented: anything missing is skipped). No
// transcript is opened; of one only its date is looked at.
import AgentsCore
import Foundation

public enum Subtasks {
    /// The descriptions of the subtasks running now: not finished, and written to in the last 30 minutes.
    public static func running(in folder: URL, now: Date) -> [String] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        func date(_ name: String) -> Date? {
            (try? fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path))?[.modificationDate] as? Date
        }
        return names.filter { $0.hasSuffix(".meta.json") }.sorted().compactMap { name in
            let last = date(String(name.dropLast(10)) + ".jsonl") ?? date(name)
            guard let last, now.timeIntervalSince(last) < 1800,
                  let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                  let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  j["finished"] as? Bool != true,
                  let what = j["description"] as? String ?? j["agentType"] as? String else { return nil }
            return what
        }
    }

    /// The folder for a session id, wherever its project is.
    public static func folder(session: String, claude: URL) -> URL? {
        let projects = claude.appendingPathComponent("projects")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? []
        return names.lazy.map { projects.appendingPathComponent($0).appendingPathComponent(session + "/subagents") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// What an Antigravity session's own status line last said.
public struct AgyState: Codable, Equatable, Sendable {
    public var state: AgentState
    public var folder: String
    public var subtasks: Int
    public init(_ input: BarInput) {
        let said: AgentState = switch input.agentState {
        case "idle": .idle
        case "working", "tool_use", "reviewing", "initializing": .working
        case "authenticating", "error": .needsYou
        default: .running
        }
        state = input.confirmationPending ? .needsYou : said
        (folder, subtasks) = (input.folder ?? "?", input.subtasks.count)
    }
}

public struct AgentCache {
    public struct Contents: Codable, Equatable, Sendable {
        public var at: Double
        public var agents: [AgentEntry]
        public init(at: Double, agents: [AgentEntry]) { (self.at, self.agents) = (at, agents) }
    }

    public static let interval = 5.0
    public let folder: URL
    public init(folder: URL) { self.folder = folder }
    private var file: URL { folder.appendingPathComponent("agents.cache") }
    private func agyFile(_ pid: Int32) -> URL { folder.appendingPathComponent("agy-\(pid).state") }

    public func read() -> Contents? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Contents.self, from: $0) }
    }

    public func isDue(now: Date) -> Bool { now.timeIntervalSince1970 - (read()?.at ?? 0) >= Self.interval }

    public func record(agy state: AgyState, pid: Int32) {
        if let data = try? JSONEncoder().encode(state) { writePrivate(data, to: agyFile(pid)) }
    }

    public func agyState(pid: Int32) -> AgyState? {
        (try? Data(contentsOf: agyFile(pid))).flatMap { try? JSONDecoder().decode(AgyState.self, from: $0) }
    }

    /// Rebuilds the file unless it is fresh or another process is at it. True when it wrote.
    @discardableResult
    public func refresh(now: Date, collect: () -> [AgentEntry]) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = open(folder.appendingPathComponent("agents.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return false }
        defer { close(lock) } // the lock goes with the descriptor, also when the process dies
        guard flock(lock, LOCK_EX | LOCK_NB) == 0, isDue(now: now),
              let data = try? JSONEncoder().encode(Contents(at: now.timeIntervalSince1970, agents: collect())) else { return false }
        writePrivate(data, to: file)
        return true
    }

    /// The entries in the answer of `claude agents --json`. The engine reads the state; the names and ids that it
    /// leaves out are read here.
    public static func claudeEntries(_ data: Data, subtasks: (String) -> Int) -> [AgentEntry] {
        struct Extra: Decodable {
            var sessionId, id, name, kind: String?
            var startedAt: Double?
        }
        guard let listed = ClaudeAgents.parse(data), let extras = try? JSONDecoder().decode([Extra].self, from: data) else { return [] }
        return zip(listed, extras).compactMap { agent, extra in
            // Ids become path and command words.
            guard let id = extra.sessionId ?? extra.id, isPlainID(id) else { return nil }
            let live = agent.pid != nil
            let name = extra.name.flatMap { $0.isEmpty ? nil : $0 } ?? folderName(agent.cwd)
            // With no process it is stopped, and marks nothing.
            var entry = AgentEntry(id: id, name: name, state: live ? agent.agentState : .idle, subtasks: live ? subtasks(id) : 0, live: live)
            (entry.cwd, entry.pid, entry.started) = (agent.cwd, agent.pid, extra.startedAt.map { $0 / 1000 })
            if extra.kind == "background" { entry.job = extra.id.flatMap { isPlainID($0) ? $0 : nil } }
            return entry
        }
    }
}

/// Letters, digits, "-" and "_", not starting like a flag.
func isPlainID(_ s: String) -> Bool {
    !s.isEmpty && s.first != "-" && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
}

func writePrivate(_ data: Data, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                             attributes: [.posixPermissions: 0o700])
    let tmp = url.appendingPathExtension("tmp\(getpid())")
    FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600])
    rename(tmp.path, url.path)
}
