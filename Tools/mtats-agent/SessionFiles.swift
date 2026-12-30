// SPDX-License-Identifier: MIT
// What the status line helper keeps: one small file for each session and a log of readings. Numbers, the
// session id, the model's and the folder's name. Never a prompt, a reply, a transcript path or an email address: the fields
// below are all that is ever written.
import AgentsCore
import Foundation

/// One status line call, or (with `unmetered`) a note that a session without a status line was busy.
public struct UsageReading: Codable, Equatable, Sendable {
    public var at: Double
    public var sessionID: String
    /// The process key of the session, which joins a reading to its load. One process can hold several ids.
    public var key: String?
    public var costUSD: Double?
    public var tokens: Int?
    public var weeklyPercent: Double?
    public var resetsAt: Double?
    public var unmetered: Bool?
    /// When the session last heard something new about the limit: 0 for never proven, nil from before this was kept.
    public var limitAt: Double?
    public var owner: String { key ?? sessionID }
    public init(at: Double, sessionID: String, key: String? = nil, costUSD: Double? = nil, tokens: Int? = nil,
                weeklyPercent: Double? = nil, resetsAt: Double? = nil, unmetered: Bool? = nil) {
        (self.at, self.sessionID, self.key, self.costUSD, self.tokens) = (at, sessionID, key, costUSD, tokens)
        (self.weeklyPercent, self.resetsAt, self.unmetered) = (weeklyPercent, resetsAt, unmetered)
    }

    /// The same numbers as before add nothing: a status line that only redraws is not logged.
    func says(sameAs other: UsageReading) -> Bool {
        var a = self
        (a.at, a.limitAt) = (other.at, other.limitAt)
        return a == other
    }
}

public struct SessionFile: Codable, Equatable, Sendable {
    public var tool: String
    public var folder: String
    public var reading: UsageReading
    public var subtasks: Int?
    public var model: String?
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
    private var log: URL { folder.appendingPathComponent("readings.jsonl") }
    private var loads: URL { folder.appendingPathComponent("load.json") }

    public func record(_ file: SessionFile) {
        let url = folder.appendingPathComponent("\(file.tool)-\(file.reading.sessionID).json")
        let old = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SessionFile.self, from: $0) }
        var new = file
        // A limit that is absent keeps the last one seen, with no new reading of it in the log.
        new.subtasks = file.subtasks ?? old?.subtasks
        // A redraw with the same numbers is no news of the limit, and a session seen first has proven nothing.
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
        if let old, new.reading.says(sameAs: old.reading) { return }
        var logged = new.reading
        (logged.weeklyPercent, logged.resetsAt) = (file.reading.weeklyPercent, file.reading.resetsAt)
        append(logged)
    }

    /// What a session's own status line last said, or nil when it never had one.
    public func file(tool: String, id: String) -> SessionFile? {
        guard !id.contains("/") else { return nil }
        return (try? Data(contentsOf: folder.appendingPathComponent("\(tool)-\(id).json")))
            .flatMap { try? JSONDecoder().decode(SessionFile.self, from: $0) }
    }

    public func append(_ reading: UsageReading) {
        guard var line = try? JSONEncoder().encode(reading) else { return }
        line.append(10)
        prepare()
        trim()
        let fd = open(log.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = line.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } // one write, so lines never mix
    }

    /// The log stays under 1 MB: at the cap the older half goes, at a line's end.
    public static let logCap = 1 << 20
    private func trim() {
        let size = (try? FileManager.default.attributesOfItem(atPath: log.path))?[.size] as? Int ?? 0
        guard size >= Self.logCap - 512, let data = try? Data(contentsOf: log) else { return }
        let half = data.suffix(Self.logCap / 2)
        let from = half.firstIndex(of: 10).map { $0 + 1 } ?? half.endIndex
        writePrivate(Data(half[from...]), to: log)
    }

    public func files() -> [SessionFile] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".json") && $0 != "load.json" }.compactMap {
            (try? Data(contentsOf: folder.appendingPathComponent($0))).flatMap { try? JSONDecoder().decode(SessionFile.self, from: $0) }
        }
    }

    public func readings() -> [UsageReading] {
        let data = (try? Data(contentsOf: log)) ?? Data()
        return data.split(separator: 10).compactMap { try? JSONDecoder().decode(UsageReading.self, from: $0) }
    }

    public func loadRecords() -> [String: SessionLoad] {
        (try? Data(contentsOf: loads)).flatMap { try? JSONDecoder().decode([String: SessionLoad].self, from: $0) } ?? [:]
    }

    /// Keeps the highest figures seen for a session, so a sampler that starts again loses nothing.
    public func record(_ snapshot: AgentSnapshot) {
        var all = loadRecords()
        for var s in snapshot.sessions {
            if let old = all[s.key] {
                s.cpuMs = max(s.cpuMs, old.cpuMs)
                s.peakFootprint = max(s.peakFootprint, old.peakFootprint)
                s.peakProcesses = max(s.peakProcesses, old.peakProcesses)
                s.sessionID = s.sessionID ?? old.sessionID
            }
            all[s.key] = s
        }
        write(all, to: loads)
    }

    private func prepare() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func write(_ value: some Encodable, to url: URL) {
        if let data = try? JSONEncoder().encode(value) { writePrivate(data, to: url) }
    }
}
