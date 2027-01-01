// SPDX-License-Identifier: MIT
// What the status line helper keeps: one small file for each session. Numbers, the
// session id and the folder's name. Never a prompt, a reply, a transcript path or an email address: the fields
// below are all that is ever written.
import AgentsCore
import Foundation

/// One status line call.
public struct UsageReading: Codable, Equatable, Sendable {
    public var at: Double
    public var sessionID: String
    /// The process key of the session. One process can hold several ids.
    public var key: String?
    public var costUSD: Double?
    public var tokens: Int?
    public var weeklyPercent: Double?
    public var resetsAt: Double?
    /// When the session last heard something new about the limit: 0 for never proven, nil from before this was kept.
    public var limitAt: Double?
    public init(at: Double, sessionID: String, key: String? = nil, costUSD: Double? = nil, tokens: Int? = nil,
                weeklyPercent: Double? = nil, resetsAt: Double? = nil) {
        (self.at, self.sessionID, self.key, self.costUSD, self.tokens) = (at, sessionID, key, costUSD, tokens)
        (self.weeklyPercent, self.resetsAt) = (weeklyPercent, resetsAt)
    }
}

public struct SessionFile: Codable, Equatable, Sendable {
    public var tool: String
    public var folder: String
    public var reading: UsageReading
    public var subtasks: Int?
}

public enum StatusLine {
    /// Picks the fields out of a tool's status line JSON. Nil when it names no usable session.
    public static func parse(_ input: Data, key: String?, now: Date, tool: String = "claude") -> SessionFile? {
        guard let j = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any], let id = j["session_id"] as? String,
              !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        func dig(_ path: String...) -> Any? { path.reduce(j as Any?) { ($0 as? [String: Any])?[$1] } }
        // Bounded, so that no payload can trap an Int conversion.
        func number(_ x: Any?) -> Double? { (x as? NSNumber).map(\.doubleValue).flatMap { abs($0) < 1e15 ? $0 : nil } }
        let cwd = dig("workspace", "current_dir") as? String ?? j["cwd"] as? String
        let tokens = [number(dig("context_window", "total_input_tokens")), number(dig("context_window", "total_output_tokens"))].compactMap { $0 }
        let percent = number(dig("rate_limits", "seven_day", "used_percentage"))
        let resets = number(dig("rate_limits", "seven_day", "resets_at"))
        return SessionFile(tool: tool, folder: folderName(cwd), reading: UsageReading(
            at: now.timeIntervalSince1970, sessionID: id, key: key, costUSD: number(dig("cost", "total_cost_usd")),
            tokens: tokens.isEmpty ? nil : Int(tokens.reduce(0, +)),
            weeklyPercent: resets == nil ? nil : percent, resetsAt: percent == nil ? nil : resets))
    }
}

public struct SessionStore {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public func record(_ file: SessionFile) {
        let url = folder.appendingPathComponent("\(file.tool)-\(file.reading.sessionID).json")
        let old = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SessionFile.self, from: $0) }
        var new = file
        new.subtasks = file.subtasks ?? old?.subtasks
        // A limit that is absent keeps the last one seen. A redraw with the same numbers is no news of the limit, and a session seen first has proven nothing.
        if new.reading.weeklyPercent == nil {
            (new.reading.weeklyPercent, new.reading.resetsAt) = (old?.reading.weeklyPercent, old?.reading.resetsAt)
            new.reading.limitAt = old?.reading.limitAt ?? 0
        } else if let was = old?.reading {
            let r = new.reading
            let news = r.costUSD != was.costUSD || r.tokens != was.tokens || r.weeklyPercent != was.weeklyPercent || r.resetsAt != was.resetsAt
            new.reading.limitAt = news ? r.at : was.limitAt ?? 0
        } else {
            new.reading.limitAt = 0
        }
        write(new, to: url)
        // Only news says something of the limit: a redraw or a first sight does not.
        if file.tool == "claude", file.reading.weeklyPercent != nil, new.reading.limitAt == file.reading.at { hear(file.reading) }
    }

    /// The week's figure, in week.state. Within one week it never goes down: a session that resumes says an old,
    /// lower percent with a new time. A later reset time starts over. A real correction by Anthropic is believed
    /// once two sessions or more have said less for ten minutes with nobody saying the higher figure in between.
    private struct Week: Codable {
        struct Figure: Codable { var weeklyPercent, resetsAt: Double }
        var reading: Figure
        var lower: [String: Double] = [:]
        var since = 0.0
    }

    private func hear(_ r: UsageReading) {
        guard let percent = r.weeklyPercent, let resets = r.resetsAt else { return }
        // One session at a time, or a late write could take the figure back down.
        let lock = open(folder.appendingPathComponent("week.lock").path, O_CREAT | O_RDWR, 0o600)
        defer { if lock >= 0 { close(lock) } }
        if lock >= 0 { flock(lock, LOCK_EX) }
        let url = folder.appendingPathComponent("week.state")
        var week = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Week.self, from: $0) }
            ?? Week(reading: .init(weeklyPercent: percent, resetsAt: resets))
        if resets < week.reading.resetsAt { return }
        if resets > week.reading.resetsAt || percent >= week.reading.weeklyPercent {
            week = Week(reading: .init(weeklyPercent: percent, resetsAt: resets))
        } else {
            if week.lower.count < 2 { week.since = r.at } // the ten minutes start when a second one joins
            week.lower[r.sessionID] = percent
            if week.lower.count >= 2, r.at - week.since >= 600, let highest = week.lower.values.max() {
                week = Week(reading: .init(weeklyPercent: highest, resetsAt: resets))
            }
        }
        write(week, to: url)
    }

    private func write(_ value: some Encodable, to url: URL) {
        if let data = try? JSONEncoder().encode(value) { writePrivate(data, to: url) }
    }
}
