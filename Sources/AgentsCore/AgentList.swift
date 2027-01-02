// SPDX-License-Identifier: MIT
// The one list of agents. The panel and the terminal bar both draw it, with its order, words and totals.
// Sources: `claude agents --json` (documented), the process table, what an Antigravity status line told us, and
// the `subagents/*.meta.json` files Claude Code keeps (not documented: anything missing is skipped). No
// transcript is opened; of one only its date is looked at. A name is shown on this Mac, never logged or sent.
import Foundation

public enum AgentState: Int, Sendable, Codable, Comparable {
    case needsYou, working, running, idle
    /// Idle comes before those only known to run.
    private var rank: Int { [0, 1, 3, 2][rawValue] }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
    public var word: String { ["needs you", "working", "running", "idle"][rawValue] }
}

public struct AgentEntry: Codable, Equatable, Sendable {
    public var tool, id, name: String
    public var state: AgentState
    public var subtasks: Int
    /// False when the tool lists it but no process runs: it sorts after the live ones.
    public var live: Bool
    /// Where it is, the id `claude attach` takes, the process, the start in seconds since 1970.
    public var cwd, job: String?
    public var pid: Int32?
    public var started: Double?
    public var waitingFor: String?
    /// The name of the Claude Code session that started an agent of another tool.
    public var startedBy: String?
    public var toolName: String { ["claude": "Claude Code", "antigravity": "Antigravity", "codex": "Codex", "glm": "GLM"][tool] ?? tool }
    public var toolShort: String { ["claude": "Claude", "antigravity": "agy", "codex": "codex", "glm": "GLM"][tool] ?? tool }
    public init(tool: String = "claude", id: String, name: String, state: AgentState, subtasks: Int = 0, live: Bool = true) {
        (self.tool, self.id, self.name, self.state, self.subtasks, self.live) = (tool, id, name, state, subtasks, live)
    }

    public var folder: String { folderName(cwd) }
    /// The state in words, with what it waits for.
    public var words: String {
        guard live else { return "stopped" }
        return state.word + (state == .needsYou ? waitingFor.map { ": " + $0 } ?? "" : "")
    }
}

public struct AgentTotals: Equatable, Sendable {
    public var live, waiting, stopped: Int
    public var headline: String {
        (live == 0 ? "None running" : "\(live) agent" + (live == 1 ? "" : "s")) + (waiting > 0 ? " · \(waiting) need\(waiting == 1 ? "s" : "") you" : "")
    }
    public var stoppedWords: String? { stopped > 0 ? "+\(stopped) stopped" : nil }
}

public enum AgentList {
    /// The live ones first, those that need the person before the rest.
    public static func sorted(_ agents: [AgentEntry]) -> [AgentEntry] {
        agents.sorted { ($0.live ? 0 : 1, $0.state, $0.name, $0.id) < ($1.live ? 0 : 1, $1.state, $1.name, $1.id) }
    }

    /// Only a live one can need the person: one that is gone must not keep the mark on.
    public static func totals(_ agents: [AgentEntry]) -> AgentTotals {
        let live = agents.filter(\.live)
        return AgentTotals(live: live.count, waiting: live.filter { $0.state == .needsYou }.count, stopped: agents.count - live.count)
    }

    /// "2 idle", or nil when none that runs is idle.
    public static func idleWords(_ agents: [AgentEntry]) -> String? {
        let n = agents.filter { $0.live && $0.state == .idle }.count
        return n > 0 ? "\(n) idle" : nil
    }

    /// `listed` is what Claude Code last said, or nil when it cannot be asked: its sessions are then found by
    /// their files. The other tools are always found by their processes.
    public static func make(listed: [ListedAgent]?, table: [ProcessRecord], source: ProcessSource, roots: AgentRoots = AgentRoots(),
                            uid: UInt32 = getuid(), agy: (Int32) -> AgyState? = { _ in nil },
                            subtasks: (String) -> Int = { _ in 0 }, now: Date = Date(),
                            noted: (String) -> Date? = { JobNote.read(job: $0)?.updated }) -> [AgentEntry] {
        let current = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        // With a list, no pid is claude's here: its sessions come from the list.
        let found = roots.sessions(table, claudePIDs: listed == nil ? roots.claudePIDs() : [], uid: uid, source: source)
        // tmux with no client attached has no tab to go to.
        let detached = !table.contains { $0.name == "tmux" && $0.ppid != 1 && $0.uid == uid }
        func tabless(_ pid: Int32) -> Bool { detached && sequence(first: pid) { current[$0]?.ppid }.prefix(64).contains { current[$0]?.name == "tmux" } }
        var out = found.compactMap { pid, tool -> AgentEntry? in
            guard let process = current[pid] else { return nil }
            let said = tool == "antigravity" ? agy(pid) : nil
            let cwd = source.workingDirectory(pid)
            var entry = AgentEntry(tool: tool, id: process.key, name: cwd.map { folderName($0) } ?? said?.folder ?? "?",
                                   state: said?.state ?? .running, subtasks: said?.subtasks ?? 0)
            (entry.cwd, entry.pid, entry.started) = (cwd, pid, Double(process.start) / 1e6)
            return entry
        }
        for agent in listed ?? [] {
            let pid = agent.pid.flatMap { current[$0]?.uid == uid ? $0 : nil }
            let live = pid != nil
            // Ids become path and command words. One with no process stays only while it waits for an answer: `state`
            // can say "working" long after the process is gone, so such a one is left out. A question nobody touched for
            // three days is over too.
            guard let id = agent.sessionId ?? agent.id ?? pid.flatMap({ current[$0]?.key }), isPlainID(id),
                  live || (agent.agentState == .needsYou && agent.id.flatMap(noted).map { now.timeIntervalSince($0) < 3 * 86400 } ?? true) else { continue }
            let given = String(cleanText(agent.name ?? "").prefix(80))
            // With no process it is stopped, and marks nothing.
            var entry = AgentEntry(id: id, name: given.isEmpty ? folderName(agent.cwd) : given, state: live ? agent.agentState : .idle,
                                   subtasks: live ? subtasks(id) : 0, live: live)
            // Idle, nothing running, and no tab (a background job or a detached tmux): over, so not listed.
            if let pid, entry.state == .idle, entry.subtasks == 0, agent.status != "shell", agent.kind == "background" || tabless(pid) { continue }
            (entry.cwd, entry.pid, entry.started) = (agent.cwd, pid, agent.startedAt.map { $0 / 1000 })
            entry.waitingFor = live ? agent.waitingFor.map { String(cleanText($0).prefix(40)) } : nil
            if agent.kind == "background" { entry.job = agent.id.flatMap { isPlainID($0) ? $0 : nil } }
            out.append(entry)
        }
        // Who started an agent of another tool: the nearest Claude Code session above its process.
        let claude = Dictionary(out.compactMap { a in a.tool == "claude" ? a.pid.map { ($0, a.name) } : nil }, uniquingKeysWith: { a, _ in a })
        for i in out.indices where out[i].tool != "claude" {
            var at = current[out[i].pid ?? 0]?.ppid ?? 0, hops = 0
            while at > 1, claude[at] == nil, hops < 64 { at = current[at]?.ppid ?? 0; hops += 1 }
            out[i].startedBy = claude[at]
        }
        // Two of one name, as two unnamed ones in one folder, are told apart by their process or id.
        let names = Dictionary(out.map { ($0.name, 1) }, uniquingKeysWith: +)
        for i in out.indices where names[out[i].name]! > 1 {
            out[i].name += " (\(out[i].pid.map { "\($0)" } ?? String(out[i].id.prefix(4))))"
        }
        return sorted(out)
    }
}

/// The names in a folder, each with the open folder to ask about it. Foundation's listings and attributes read far
/// more than is asked for, extended attributes among it.
public func scan(_ path: String, _ body: (Int32, String) -> Void) {
    guard let dir = opendir(path) else { return }
    defer { closedir(dir) }
    while let entry = readdir(dir) {
        let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self) }
        if name != ".", name != ".." { body(dirfd(dir), name) }
    }
}

/// Of a link itself, not of what it points at.
public func status(_ folder: Int32, _ name: String) -> (size: Int, mode: mode_t, modified: Date)? {
    var s = stat()
    guard fstatat(folder, name, &s, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
    return (Int(s.st_size), s.st_mode, Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec) + Double(s.st_mtimespec.tv_nsec) / 1e9))
}

public enum Subtasks {
    /// The descriptions of the subtasks running now: not finished, and written to in the last 30 minutes.
    public static func running(in folder: URL, now: Date) -> [String] {
        var found: [(name: String, what: String)] = []
        scan(folder.path) { at, name in
            guard name.hasSuffix(".meta.json"),
                  let last = (status(at, String(name.dropLast(10)) + ".jsonl") ?? status(at, name))?.modified,
                  now.timeIntervalSince(last) < 1800,
                  let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                  let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  j["finished"] as? Bool != true,
                  let what = j["description"] as? String ?? j["agentType"] as? String else { return }
            found.append((name, what))
        }
        return found.sorted { $0.name < $1.name }.map(\.what)
    }

    /// The folder for a session id, wherever its project is.
    public static func folder(session: String, claude: URL) -> URL? {
        let projects = claude.appendingPathComponent("projects").path
        var found: String?
        scan(projects) { at, name in
            let inside = name + "/" + session + "/subagents"
            if found == nil, status(at, inside) != nil { found = projects + "/" + inside }
        }
        return found.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// How many run now in the session of this id.
    public static func count(session: String, claude: URL = claudeFolder(), now: Date = Date()) -> Int {
        folder(session: session, claude: claude).map { running(in: $0, now: now).count } ?? 0
    }

    public static func claudeFolder(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        URL(fileURLWithPath: environment["CLAUDE_CONFIG_DIR"] ?? (environment["HOME"] ?? NSHomeDirectory()) + "/.claude")
    }
}

/// What an Antigravity session's own status line last said.
public struct AgyState: Codable, Equatable, Sendable {
    public var state: AgentState
    public var folder: String
    public var subtasks: Int
    public init(state: AgentState, folder: String, subtasks: Int) {
        (self.state, self.folder, self.subtasks) = (state, folder, subtasks)
    }

    public static func read(folder: URL, pid: Int32) -> AgyState? {
        (try? Data(contentsOf: folder.appendingPathComponent("agy-\(pid).state")))
            .flatMap { try? JSONDecoder().decode(AgyState.self, from: $0) }
    }
}

/// Names come from outside: no control or direction characters may be drawn.
public func cleanText(_ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.map {
        $0.properties.generalCategory == .control || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) ? " " : $0
    })).trimmingCharacters(in: .whitespaces)
}

/// Letters, digits, "-" and "_", not starting like a flag.
public func isPlainID(_ s: String) -> Bool {
    !s.isEmpty && s.first != "-" && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
}
