// SPDX-License-Identifier: MIT
// The person's one goal and the threads under it: the live sessions of one folder are a thread. The mod writes
// goal.json and orders the threads by the same rules (mods/mtats/hooks/goal.ts).
import Foundation

public struct Goal: Equatable, Sendable {
    public var goal = ""
    public var projects: [String] = []
    public var lines: [String: String] = [:]
    public init(goal: String = "", projects: [String] = [], lines: [String: String] = [:]) {
        (self.goal, self.projects, self.lines) = (goal, projects, lines)
    }

    public struct Thread: Equatable, Sendable {
        public var folder, line: String
        public var waiting, working, idle, ended: Int
        public var belongs: Bool
        public var words: String {
            [belongs ? "" : "off goal", Goal.clean(line, 60), waiting > 0 ? "\(waiting) wait\(waiting == 1 ? "s" : "")" : "",
             working > 0 ? "\(working) working" : "", idle > 0 ? "\(idle) idle" : "", ended > 0 ? "\(ended) ended today" : ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    static func clean(_ value: Any?, _ most: Int = 120) -> String {
        (value as? String).map { String(String.UnicodeScalarView(cleanText($0).unicodeScalars.prefix(most))) } ?? ""
    }

    /// A file that is missing or wrong means no goal.
    public static func parse(_ data: Data?) -> Goal {
        guard let raw = data.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] else { return Goal() }
        let projects = (raw["projects"] as? [Any] ?? []).map { clean($0) }.filter { !$0.isEmpty }
        let lines = (raw["lines"] as? [String: Any] ?? [:]).mapValues { clean($0) }.filter { !$0.value.isEmpty }
        return Goal(goal: clean(raw["goal"]), projects: projects, lines: lines)
    }

    public static func read(folder: URL = WeeklyLimit.folder) -> Goal {
        let url = folder.appendingPathComponent("goal.json")
        // Only an ordinary, small file: opening a pipe would never return.
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true,
              (v.fileSize ?? 0) <= 1 << 16 else { return Goal() }
        return parse(try? Data(contentsOf: url))
    }

    public func belongs(_ folder: String) -> Bool { projects.isEmpty || projects.contains(folder) }

    /// The first session that needs the person, one of the goal's before any other. `agents` in the list's order.
    public func next(_ agents: [AgentEntry]) -> String? {
        let waiting = agents.filter { $0.live && $0.state == .needsYou }
        guard let first = waiting.first(where: { belongs($0.folder) }) ?? waiting.first else { return nil }
        return "\(first.name) in \(first.folder) needs you" + (belongs(first.folder) ? "" : " (off goal)")
    }

    public func threads(_ agents: [AgentEntry], ended: [String: Int] = [:]) -> [Thread] {
        let all = Dictionary(grouping: agents.filter(\.live), by: \.folder)
        let threads = all.map { folder, own in
            Thread(folder: folder, line: lines[folder] ?? own[0].name, waiting: own.filter { $0.state == .needsYou }.count,
                   working: own.filter { $0.state == .working }.count, idle: own.filter { $0.state != .needsYou && $0.state != .working }.count,
                   ended: ended[folder] ?? 0, belongs: belongs(folder))
        }
        func rank(_ t: Thread) -> (Int, Int, String) { (t.belongs ? 0 : 1, t.waiting > 0 ? 0 : 1, t.folder) }
        return Array(threads.sorted { rank($0) < rank($1) }.prefix(6))
    }
}
