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

/// Antigravity's Gemini quota, as its status line says it, written for the panel (`limits/antigravity.json`). Of
/// the payload only `quota` is read. Written when a figure differs from the file's,
/// or after half an hour: the panel calls one over an hour old by its time.
public func recordAgyLimits(_ payload: Data, folder: URL, now: Date) {
    let quota = ((try? JSONSerialization.jsonObject(with: payload)) as? [String: Any])?["quota"] as? [String: Any]
    let limits = [("week", "gemini-weekly"), ("5 hours", "gemini-5h")].compactMap { label, key -> [String: Any]? in
        guard let bucket = quota?[key] as? [String: Any], bucket["disabled"] as? Bool != true,
              let share = bucket["remaining_fraction"] as? NSNumber, CFGetTypeID(share) != CFBooleanGetTypeID(),
              // The formatter takes no fraction of a second.
              let time = (bucket["reset_time"] as? String)?.replacing(#/\.[0-9]+/#, with: ""),
              let reset = ISO8601DateFormatter().date(from: time) else { return nil }
        return ["label": label, "percent": min(max((1 - share.doubleValue) * 100, 0), 100).rounded(), "resets": Int(reset.timeIntervalSince1970)]
    }
    let url = folder.appendingPathComponent("limits/antigravity.json")
    let old = (try? Data(contentsOf: url)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    let age = now.timeIntervalSince1970 - ((old?["at"] as? NSNumber)?.doubleValue ?? 0)
    guard !limits.isEmpty, !(0..<1800).contains(age) || (old?["limits"] as? NSArray)?.isEqual(to: limits) != true,
          let data = try? JSONSerialization.data(withJSONObject: ["tool": "antigravity", "name": "Gemini (Antigravity)",
                                                                  "at": Int(now.timeIntervalSince1970), "limits": limits]) else { return }
    writePrivate(data, to: url)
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
