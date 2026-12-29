// SPDX-License-Identifier: MIT
// The terminal bar: what a tool sent on stdin, and the lines drawn from it. No files are read here.
import AgentsCore
import Foundation

public struct BarSettings: Equatable, Sendable {
    public var lines = ["session", "agents", "subtasks"]
    public var colour = true
    public var nameLength = 18
    public init() {}

    /// Every key is optional, and a file that cannot be read means the defaults.
    public init(_ data: Data?) {
        guard let data, let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if let l = j["lines"] as? [String] { lines = l }
        if let c = (j["colour"] ?? j["color"]) as? Bool { colour = c }
        if let n = j["nameLength"] as? Int { nameLength = min(max(n, 4), 80) }
    }
}

public struct Limit: Equatable, Sendable {
    public var percent: Double
    public var resetsAt: Double?
    public init(_ percent: Double, resetsAt: Double? = nil) { (self.percent, self.resetsAt) = (percent, resetsAt) }
}

public struct BarInput: Equatable, Sendable {
    public var tool = "claude"
    public var sessionID, model, effort, transcriptPath, folder, agentState: String?
    public var context: Double?
    public var fiveHour, weekly: Limit?
    public var width: Int?
    public var confirmationPending = false
    public var subtasks: [String] = []
    public init() {}

    public init(_ data: Data) {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        func dig(_ path: String...) -> Any? { path.reduce(j as Any?) { ($0 as? [String: Any])?[$1] } }
        // Bounded, so that no payload can trap an Int conversion.
        func number(_ x: Any?) -> Double? { (x as? NSNumber).map(\.doubleValue).flatMap { abs($0) < 1e15 ? $0 : nil } }
        if j["product"] as? String == "antigravity" { tool = "antigravity" }
        sessionID = j["session_id"] as? String
        model = dig("model", "display_name") as? String ?? dig("model", "id") as? String
        effort = dig("effort", "level") as? String ?? dig("model", "effort") as? String
        transcriptPath = j["transcript_path"] as? String
        folder = folderName(dig("workspace", "current_dir") as? String ?? j["cwd"] as? String)
        context = number(dig("context_window", "used_percentage"))
        width = number(j["terminal_width"]).map { Int($0) }
        agentState = j["agent_state"] as? String
        confirmationPending = j["tool_confirmation_pending"] as? Bool ?? false
        for s in j["subagents"] as? [[String: Any]] ?? [] where s["status"] as? String == "running" {
            let name = s["name"] as? String ?? "subtask"
            subtasks.append((s["role"] as? String).map { "\(name) (\($0))" } ?? name)
        }
        func window(_ key: String) -> Limit? {
            number(dig("rate_limits", key, "used_percentage")).map { Limit($0, resetsAt: number(dig("rate_limits", key, "resets_at"))) }
        }
        (fiveHour, weekly) = (window("five_hour"), window("seven_day"))
        // Antigravity: named quota buckets. The fullest one of each kind is shown.
        let buckets = j["quota"] as? [String: [String: Any]] ?? [:]
        func bucket(_ marks: [String]) -> Limit? {
            buckets.compactMap { key, b -> Limit? in
                guard marks.contains(where: { key.lowercased().contains($0) }), b["disabled"] as? Bool != true,
                      let left = number(b["remaining_fraction"]) else { return nil }
                let reset = (b["reset_time"] as? String).flatMap { ISO8601DateFormatter().date(from: $0)?.timeIntervalSince1970 }
                return Limit((1 - left) * 100, resetsAt: reset)
            }.max { $0.percent < $1.percent }
        }
        if tool == "antigravity" { (fiveHour, weekly) = (bucket(["5h", "five", "hour"]), bucket(["week", "7d"])) }
    }
}

/// How the terminal marks and colours the states.
extension AgentState {
    var mark: String { ["!", "*", "-", "-"][rawValue] }
    var colour: String? { ["1;33", "32", "2", "2"][rawValue] }
}

/// A piece of a line with one colour, so that a line can be cut before it is painted.
private struct Piece {
    var text: String
    var colour: String?
    init(_ text: String, _ colour: String? = nil) { (self.text, self.colour) = (text, colour) }
}

public enum Bar {
    static func columns(_ c: Character) -> Int {
        guard let s = c.unicodeScalars.first else { return 0 }
        let v = s.value
        let wide = s.properties.isEmojiPresentation || (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v)
            || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFF60).contains(v) || v >= 0x20000
        return wide ? 2 : 1
    }
    public static func width(_ s: String) -> Int { s.reduce(0) { $0 + columns($1) } }

    public static func cut(_ s: String, _ limit: Int) -> String {
        if width(s) <= limit { return s }
        var out = "", used = 0
        for c in s {
            if used + columns(c) > limit - 1 { break }
            out.append(c)
            used += columns(c)
        }
        return limit > 0 ? out + "…" : ""
    }

    public static func clean(_ s: String) -> String { cleanText(s) }

    private static func render(_ pieces: [Piece], width limit: Int, colour: Bool) -> String {
        let cutting = width(pieces.map(\.text).joined()) > limit
        var out = "", left = cutting ? limit - 1 : limit
        for p in pieces where left > 0 {
            var text = p.text
            if width(text) > left { text = String(cut(text, left + 1).dropLast()) }
            left -= width(text)
            out += colour && p.colour != nil && !text.isEmpty ? "\u{1B}[\(p.colour!)m\(text)\u{1B}[0m" : text
        }
        return cutting && limit > 0 ? out + "…" : out
    }

    static func left(_ resetsAt: Double?, now: Date) -> String? {
        guard let resetsAt else { return nil }
        let s = Int(resetsAt - now.timeIntervalSince1970)
        if s <= 0 { return nil }
        if s >= 86400 { return "\(s / 86400)d\(s % 86400 / 3600)h" }
        return s >= 3600 ? "\(s / 3600)h\(String(format: "%02d", s % 3600 / 60))m" : "\(max(1, s / 60))m"
    }

    private static func session(_ input: BarInput, width limit: Int, now: Date) -> [Piece] {
        func parts(_ word: String) -> [String] {
            var out: [String] = []
            if let m = input.model { out.append(clean(m) + (input.effort.map { " " + clean($0) } ?? "")) }
            if let c = input.context { out.append("context \(Int(c))%") }
            for (name, window) in [("5h", input.fiveHour), (input.tool == "claude" ? "Claude week" : "week", input.weekly)] {
                guard let window else { continue }
                out.append("\(name) \(Int(window.percent))%" + (left(window.resetsAt, now: now).map { " \(word)\($0)" } ?? ""))
            }
            return out
        }
        var text = parts("resets ").joined(separator: " | ")
        if width(text) > limit { text = parts("").joined(separator: " | ") }
        return text.isEmpty ? [] : [Piece(text)]
    }

    private static func agents(_ all: [AgentEntry], here: String?, width limit: Int, nameLength: Int) -> [Piece] {
        guard all.count > 1 else { return [] }
        // Stopped ones are only counted.
        let totals = AgentList.totals(all), sorted = AgentList.sorted(all.filter(\.live))
        var names = nameLength
        var full = true // the tools' whole names, when every entry has room for them
        func pieces(_ a: AgentEntry, short: Bool) -> [Piece] {
            var tail = " [" + (full ? a.toolName : a.toolShort) + "]" + (short ? "" : " " + a.words)
            if !short, a.subtasks > 0 { tail += ", \(a.subtasks) subtask" + (a.subtasks == 1 ? "" : "s") }
            if a.id == here { tail += " (here)" }
            return [Piece("  "), Piece(a.state.mark + " " + cut(clean(a.name), names) + tail, a.state.colour)]
        }
        func rest(_ shown: [Int: Bool], short: Bool) -> String {
            let others = sorted.indices.filter { shown[$0] == nil }.map { sorted[$0].state }
            if short { return others.isEmpty ? "" : "+\(others.count)" }
            return [AgentState.needsYou, .working, .idle, .running].compactMap { state in
                let n = others.filter { $0 == state }.count
                return n == 0 ? nil : "+\(n) \(state == .needsYou && n > 1 ? "need you" : state.word)"
            }.joined(separator: " ")
        }
        var stopped = totals.stoppedWords
        func line(_ shown: [Int: Bool], shortRest: Bool) -> [Piece] {
            var out = [Piece(totals.headline, "1")] + sorted.indices.flatMap { i in shown[i].map { pieces(sorted[i], short: $0) } ?? [] }
            let tail = rest(shown, short: shortRest)
            if !tail.isEmpty { out.append(Piece("  " + tail, "2")) }
            if let stopped { out.append(Piece("  " + stopped, "2")) }
            return out
        }
        func fits(_ shown: [Int: Bool]) -> Bool { width(line(shown, shortRest: true).map(\.text).joined()) <= limit }
        let everyone = line(Dictionary(uniqueKeysWithValues: sorted.indices.map { ($0, false) }), shortRest: false)
        if width(everyone.map(\.text).joined()) <= limit { return everyone }
        full = false
        // Those that need the person claim their room first, without their words when that names more of them.
        let waiting = sorted.indices.filter { sorted[$0].state == .needsYou }
        var shown = Dictionary(uniqueKeysWithValues: waiting.map { ($0, false) })
        if !fits(shown) { shown = shown.mapValues { _ in true } }
        // A name that needs you is worth more than the count of stopped ones.
        if !fits(shown) { stopped = nil }
        while !fits(shown), names > min(10, nameLength) { names -= 1 }
        for i in waiting.reversed() where !fits(shown) { shown[i] = nil }
        /// Adds it in words, or bare when `bare` allows that. False when there is no room.
        func add(_ i: Int, bare: Bool) -> Bool {
            for short in bare ? [false, true] : [false] where fits(shown.merging([i: short]) { _, new in new }) {
                shown[i] = short
                return true
            }
            return false
        }
        // Then this session, then the rest in order. Idle ones are only counted on a busy Mac.
        if let mine = sorted.firstIndex(where: { $0.id == here }), shown[mine] == nil { _ = add(mine, bare: true) }
        for i in sorted.indices where shown[i] == nil && sorted[i].state != .needsYou {
            if sorted[i].state >= .idle && sorted.count > 4 { continue }
            if !add(i, bare: false) { break }
        }
        let long = line(shown, shortRest: false)
        return width(long.map(\.text).joined()) <= limit ? long : line(shown, shortRest: true)
    }

    private static func subtasks(_ names: [String], width limit: Int) -> [Piece] {
        guard !names.isEmpty else { return [] }
        let head = "\(names.count) subtask" + (names.count == 1 ? ": " : "s: ")
        let shown = min(names.count, 3, max(1, (limit - head.count) / 20))
        let more = names.count > shown ? "  +\(names.count - shown)" : ""
        let each = max(8, (limit - head.count - more.count - 3 * (shown - 1)) / shown)
        return [Piece(head, "2"), Piece(names.prefix(shown).map { cut(clean($0), each) }.joined(separator: " | ") + more)]
    }

    public static func lines(input: BarInput, agents all: [AgentEntry], here: String?, subtasks names: [String],
                             settings: BarSettings, width limit: Int, now: Date) -> [String] {
        settings.lines.compactMap { which -> String? in
            let pieces: [Piece] = switch which {
            case "session": session(input, width: limit, now: now)
            case "agents": agents(all, here: here, width: limit, nameLength: settings.nameLength)
            case "subtasks": subtasks(names, width: limit)
            default: []
            }
            let line = render(pieces, width: limit, colour: settings.colour)
            return line.isEmpty ? nil : line
        }
    }
}
