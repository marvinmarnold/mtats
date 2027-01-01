// SPDX-License-Identifier: MIT
// The screen of `mtats top`: sessions, readings and a size in, lines out. Nothing is read here.
import AgentsCore
import Foundation

public struct TopRow: Sendable {
    /// The number of `mtats term`, which is also its key from 1 to 9.
    public var number: Int
    public var name, folder, tool: String
    public var state: AgentState
    public var waitingFor: String?
    public var subtasks: Int
    public var started: Double
    /// Of the session and all below it; only read for a wide screen.
    public var cpu: Double?
    public var memory: UInt64?
    public init(number: Int, name: String, folder: String = "?", tool: String = "claude", state: AgentState, waitingFor: String? = nil,
                subtasks: Int = 0, started: Double = 0, cpu: Double? = nil, memory: UInt64? = nil) {
        (self.number, self.name, self.folder, self.tool, self.state) = (number, name, folder, tool, state)
        (self.waitingFor, self.subtasks, self.started, self.cpu, self.memory) = (waitingFor, subtasks, started, cpu, memory)
    }
}

public struct TopScreen: Sendable {
    public var readings = TopReadings()
    public var host = ""
    /// Nil until the list was read once.
    public var rows: [TopRow]?
    public var stopped = 0
    public var week: Double?
    public var weekResets: Date?
    /// Why the list may be short.
    public var notice: String?
    /// The answer to a key.
    public var message: String?
    public var colour = true
    /// No signs beyond ASCII, for a terminal or a font without them.
    public var ascii = false
    /// One snapshot for a pipe: no escape codes, no keys, every session.
    public var plain = false
    public init() {}
}

private typealias Part = (text: String, colour: String?)
private let dim = "2", red = "31"

public enum TopLayout {
    static func age(_ started: Double, now: Date) -> String {
        guard started > 0 else { return "" }
        let s = max(0, Int(now.timeIntervalSince1970 - started))
        if s >= 86400 { return "\(s / 86400)d" }
        return s >= 3600 ? "\(s / 3600)h" : "\(s / 60)m"
    }

    static func bytes(_ n: UInt64) -> String {
        let gb = Double(n) / Double(1 << 30)
        if gb >= 100 { return String(format: "%.0f GB", gb) }
        return gb >= 1 ? String(format: "%.1f GB", gb) : String(format: "%.0f MB", Double(n) / Double(1 << 20))
    }

    static func words(_ row: TopRow) -> String {
        switch row.state {
        case .needsYou:
            var why = row.waitingFor.map { Bar.clean($0) } ?? "needs you"
            if why.hasSuffix(" prompt") { why.removeLast(7) }
            return "! " + why
        case .working: return row.subtasks > 0 ? "* \(row.subtasks) subtask" + (row.subtasks == 1 ? "" : "s") : "* working"
        case .idle: return "  idle"
        default: return "  running"
        }
    }

    private static func pad(_ s: String, _ width: Int, right: Bool = false) -> String {
        let text = Bar.cut(s, width)
        let space = String(repeating: " ", count: max(0, width - Bar.width(text)))
        return right ? space + text : text + space
    }

    private static func ascii(_ s: String) -> String {
        let latin = s.replacingOccurrences(of: "…", with: "~").replacingOccurrences(of: "·", with: "-")
            .applyingTransform(.toLatin, reverse: false)?.folding(options: .diacriticInsensitive, locale: nil) ?? s
        return String(latin.unicodeScalars.map { $0.value < 127 && $0.value >= 32 ? Character($0) : "?" })
    }

    /// The parts cut to the width, then painted, so that no line can be too wide.
    private static func paint(_ parts: [Part], _ width: Int, _ screen: TopScreen) -> String {
        var out = "", left = width
        for part in parts where left > 0 {
            var text = screen.plain || screen.ascii ? ascii(part.text) : part.text
            text = Bar.cut(text, left)
            if screen.plain || screen.ascii { text = ascii(text) }
            left -= Bar.width(text)
            if let colour = part.colour, screen.colour, !screen.plain { out += "\u{1B}[\(colour)m\(text)\u{1B}[0m" } else { out += text }
        }
        while out.hasSuffix(" ") { out.removeLast() }
        return out
    }

    private static func length(_ parts: [Part]) -> Int { parts.reduce(0) { $0 + Bar.width($1.text) } }

    /// The second half at the right edge, when there is room for it.
    private static func split(_ left: [Part], _ right: [Part], _ width: Int) -> [Part] {
        let gap = width - length(left) - length(right)
        return gap > 0 ? left + [(String(repeating: " ", count: gap), nil)] + right : left
    }

    private static func head(_ screen: TopScreen, width: Int, now: Date) -> [[Part]] {
        let r = screen.readings, wide = width >= 90
        let clock = DateFormatter()
        (clock.locale, clock.dateFormat) = (Locale(identifier: "en_US_POSIX"), "HH:mm")
        var time = clock.string(from: now)
        if let booted = r.booted { time += "  up " + age(booted.timeIntervalSince1970, now: now) }
        var out = [split([("mtats  ", nil), (Bar.cut(Bar.clean(screen.host), max(4, width - time.count - 9)), dim)], [(time, dim)], width)]
        func share(_ value: Double?) -> Part {
            guard let value else { return ("..", dim) }
            return ("\(Int((value * 100).rounded()))%", value >= 0.9 ? red : nil)
        }
        let blocks = Array("▁▂▃▄▅▆▇█")
        let bars = screen.ascii || screen.plain ? "" : String(r.history.suffix(wide ? 16 : 8).map { blocks[min(7, Int($0 * 8))] })
        var cpu: [Part] = [("CPU ", dim), share(r.cpu)]
        var memory: [Part] = [("MEM ", dim), share(r.memoryUsed.flatMap { used in r.memoryTotal.map { Double(used) / Double($0) } })]
        if let used = r.memoryUsed, let total = r.memoryTotal {
            memory.append(("  \(bytes(used).replacingOccurrences(of: " GB", with: "")) of \(Int(total >> 30)) GB", nil))
        }
        if !bars.isEmpty, length(cpu) + bars.count + 1 + 3 + length(memory) <= width { cpu.append((" " + bars, nil)) }
        var disk: [Part] = [("DISK ", dim), ("..", dim)]
        if let free = r.diskFree {
            disk = [("DISK ", dim), (bytes(free) + " free", r.diskTotal.map { Double(free) < Double($0) * 0.1 } == true ? red : nil)]
        }
        let column = max(3, (wide ? 24 : 20) - length(cpu))
        let first = cpu + [(String(repeating: " ", count: column), nil)] + memory
        if wide { out.append(first + [("   ", nil)] + disk) } else { out += [first, disk] }
        var busy: [Part] = [("busiest", dim)]
        for app in r.busiest {
            let text = app.name == "nothing" && app.cpu == 0 ? "nothing" : Bar.cut(Bar.clean(app.name), 14) + " \(Int(app.cpu.rounded()))%"
            busy.append(((busy.count > 1 ? "   " : "  ") + text, nil))
        }
        if r.busiest.isEmpty { busy.append(("  ..", dim)) }
        if wide, !r.biggest.isEmpty {
            busy.append(("        memory", dim))
            for app in r.biggest { busy.append(("  " + Bar.cut(Bar.clean(app.name), 14) + " " + bytes(app.memory), nil)) }
        }
        out.append(busy)
        return out
    }

    private static func counts(_ screen: TopScreen, width: Int, now: Date) -> [Part] {
        let rows = screen.rows ?? []
        let waiting = rows.filter { $0.state == .needsYou }.count, working = rows.filter { $0.state == .working }.count
        let idle = rows.count { $0.state == .idle }, running = rows.count - waiting - working - idle
        var parts: [Part] = []
        func add(_ text: String, _ colour: String?) {
            if !parts.isEmpty { parts.append(("   ", nil)) }
            parts.append((text, colour))
        }
        if waiting > 0 { add("\(waiting) need\(waiting == 1 ? "s" : "") you", "1;33") }
        if working > 0 { add("\(working) working", "32") }
        if idle > 0 { add("\(idle) idle", dim) }
        if running > 0 { add("\(running) running", dim) }
        if parts.isEmpty { add(screen.rows == nil ? "Reading the agents" : "No agents running", dim) }
        guard let week = screen.week else { return parts }
        var right: [Part] = [("week ", dim), ("\(Int(week))%", week >= 90 ? red : nil)]
        if width >= 90, let left = Bar.left(screen.weekResets?.timeIntervalSince1970, now: now) { right.append((" resets " + left, dim)) }
        return split(parts, right, width)
    }

    private static func table(_ rows: [TopRow]?, width: Int, now: Date) -> (title: [Part], row: (TopRow) -> [Part]) {
        let wide = width >= 90, aged = width >= 40
        let state = wide ? 21 : 15, extra = wide ? 36 : 0
        let name = max(6, min(wide ? 28 : 40, width - 4 - 1 - state - (aged ? 5 : 0) - extra - 1))
        func line(_ n: String, _ agent: String, _ words: Part, _ age: String, _ more: [String]) -> [Part] {
            var parts: [Part] = [(pad(n, 2, right: true) + "  ", nil), (pad(agent, name) + " ", nil), (pad(words.text, state), words.colour)]
            if aged { parts.append((" " + pad(age, 4, right: true), nil)) }
            if wide { parts.append(("   " + pad(more[0], 10) + " " + pad(more[1], 6) + pad(more[2], 5, right: true) + pad(more[3], 9, right: true), nil)) }
            return parts
        }
        let title = line("#", "agent", ("state", nil), "age", ["folder", "tool", "CPU", "memory"]).map { Part($0.text, dim) }
        return (title, { row in
            let colour = [AgentState.needsYou: "1;33", .working: "32"][row.state] ?? dim
            let tool = ["claude": "Claude", "antigravity": "agy", "glm": "GLM"][row.tool] ?? row.tool
            var parts = line("\(row.number)", Bar.clean(row.name), (words(row), colour), age(row.started, now: now),
                             [Bar.clean(row.folder), tool, row.cpu.map { "\(Int($0.rounded()))%" } ?? "", row.memory.map { bytes($0) } ?? ""])
            if row.state >= .idle { parts = parts.map { Part($0.text, dim) } }
            return parts
        })
    }

    /// Those that need you first, then working, then the rest. With more than `room`, idle ones fold first,
    /// then working ones; those that need you only when nothing else is left.
    static func fold(_ rows: [TopRow], room: Int) -> (shown: [TopRow], folded: String?) {
        var shown = rows.sorted { (min($0.state, .idle), $0.number) < (min($1.state, .idle), $1.number) }
        guard shown.count > room else { return (shown, nil) }
        var gone: [AgentState: Int] = [:]
        while shown.count > max(0, room - 1), let last = shown.popLast() { gone[min(last.state, .idle), default: 0] += 1 }
        let words = [(AgentState.needsYou, "need you"), (.working, "working"), (.idle, "idle")]
            .compactMap { state, word in gone[state].map { "+\($0) \(word)" } }
        return (shown, words.joined(separator: "  "))
    }

    private static func wrap(_ text: String, _ width: Int) -> [String] {
        var out: [String] = []
        for word in text.split(separator: " ").map(String.init) {
            if let last = out.last, Bar.width(last) + 1 + Bar.width(word) <= width { out[out.count - 1] = last + " " + word } else { out.append(word) }
        }
        return out
    }

    /// No line is wider than `width`, and with a height there are no more lines than that.
    public static func lines(_ screen: TopScreen, width: Int, height: Int?, now: Date) -> [String] {
        let table = table(screen.rows, width: width, now: now)
        var top = head(screen, width: width, now: now) + [[], counts(screen, width: width, now: now)]
        if let notice = screen.notice { top.append([(notice, dim)]) }
        let rows = screen.rows ?? []
        if !rows.isEmpty { top.append(table.title) }
        var foot: [[Part]] = []
        if !screen.plain {
            if let message = screen.message {
                foot = [[]] + wrap(message, width).map { [($0, "1")] }
            } else {
                let keys = "1-9 open   Enter next waiting   q quit"
                foot = [[], [(Bar.width(keys) <= width ? keys : "1-9 open  Enter next  q quit", dim)]]
            }
        }
        let stopped: [[Part]] = screen.stopped > 0 ? [[("    +\(screen.stopped) stopped", dim)]] : []
        let room = height.map { max(1, $0 - top.count - foot.count - stopped.count) } ?? rows.count
        let (shown, folded) = fold(rows, room: room)
        var body = shown.map(table.row)
        if let folded { body.append([("    " + folded, dim)]) }
        var all = top + body + stopped + foot
        // A very low screen loses the empty lines first, then the last ones.
        if let height, all.count > height { all.removeAll { $0.isEmpty } }
        return all.prefix(height ?? all.count).map { paint($0, width, screen) }
    }
}
