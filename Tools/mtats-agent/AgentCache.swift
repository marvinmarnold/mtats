// SPDX-License-Identifier: MIT
// The list of sessions (AgentsCore makes it), shared by every bar on this Mac: one file, rebuilt at most every 5 s
// by one process.
import AgentsCore
import Foundation

public extension AgyState {
    init(_ input: BarInput) {
        let said: AgentState = switch input.agentState {
        case "idle": .idle
        case "working", "tool_use", "reviewing", "initializing": .working
        case "authenticating", "error": .needsYou
        default: .running
        }
        self.init(state: input.confirmationPending ? .needsYou : said, folder: input.folder ?? "?", subtasks: input.subtasks.count)
    }
}

public struct AgentCache {
    public struct Contents: Codable, Equatable, Sendable {
        public var at: Double
        public var agents: [AgentEntry]
        /// Background sessions left out of `agents` for having no process (`AgentList.unrun`).
        public var unrun: Int?
        public init(at: Double, agents: [AgentEntry], unrun: Int? = nil) { (self.at, self.agents, self.unrun) = (at, agents, unrun) }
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

    public func agyState(pid: Int32) -> AgyState? { AgyState.read(folder: folder, pid: pid) }

    /// Rebuilds the file unless it is fresh or another process is at it. True when it wrote.
    @discardableResult
    public func refresh(now: Date, unrun: () -> Int? = { nil }, collect: () -> [AgentEntry]) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = open(folder.appendingPathComponent("agents.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return false }
        defer { close(lock) } // the lock goes with the descriptor, also when the process dies
        guard flock(lock, LOCK_EX | LOCK_NB) == 0, isDue(now: now),
              let data = try? JSONEncoder().encode(Contents(at: now.timeIntervalSince1970, agents: collect(), unrun: unrun())) else { return false }
        writePrivate(data, to: file)
        return true
    }

}

func writePrivate(_ data: Data, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                             attributes: [.posixPermissions: 0o700])
    let tmp = url.appendingPathExtension("tmp\(getpid())")
    FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600])
    rename(tmp.path, url.path)
}
