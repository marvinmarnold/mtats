// SPDX-License-Identifier: MIT
// The screen of `mtats top`: sessions, readings and a size in, lines out. Nothing is read here.
import AgentsCore
import Foundation

public struct TopScreen: Sendable {
    public var readings = TopReadings()
    public var host = ""
    /// In the order shown, which is the order of the keys. Nil until the list was read once.
    public var rows: [AgentEntry]?
    public var stopped = 0
    public var week: Double?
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
    /// Those that need you, then working, then the rest. Within each, a session stays where it was and a new one
    /// goes to the end, so that the number to press moves only when a state changes.
    static func order(_ agents: [AgentEntry], previous: [String]) -> [AgentEntry] {
        let place = Dictionary(previous.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        func key(_ a: AgentEntry) -> (AgentState, Int, Double, String) {
            (min(a.state, .idle), place[a.id] ?? .max, a.started ?? 0, a.id)
        }
        return agents.filter(\.live).sorted { key($0) < key($1) }
    }

    /// The row a digit means. None right after the rows moved: the finger may have aimed at what was there before.
    static func choice(digit: Int, rows: [AgentEntry], sinceMoved: TimeInterval) -> AgentEntry? {
        sinceMoved >= 0.5 && digit >= 1 && digit <= rows.count ? rows[digit - 1] : nil
    }

    static func age(_ started: Double, now: Date) -> String {
        guard started > 0 else { return "" }
        let s = max(0, Int(now.timeIntervalSince1970 - started))
        if s >= 86400 { return "\(s / 86400)d" }
        return s >= 3600 ? "\(s / 3600)h" : "\(s / 60)m"
    }

    static func gigabytes(_ n: UInt64) -> String {
        let gb = Double(n) / Double(1 << 30)
        return String(format: gb >= 100 ? "%.0f" : "%.1f", gb)
    }

    static func words(_ a: AgentEntry) -> String {
        switch a.state {
        case .needsYou:
            var why = a.waitingFor.map { Bar.clean($0) } ?? "needs you"
            if why.hasSuffix(" prompt") { why.removeLast(7) }
            return "! " + why
        case .working: return a.subtasks > 0 ? "* \(a.subtasks) subtask" + (a.subtasks == 1 ? "" : "s") : "* working"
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
        let latin = s.replacingOccurrences(of: "…", with: "~").applyingTransform(.toLatin, reverse: false)?
            .folding(options: .diacriticInsensitive, locale: nil) ?? s
        return String(latin.unicodeScalars.map { $0.value < 127 && $0.value >= 32 ? Character($0) : "?" })
    }

    /// A control character, or one that turns the direction of the text or breaks the line.
    private static func unsafe(_ s: Unicode.Scalar) -> Bool {
        s.properties.generalCategory == .control || [0x061C, 0x200E, 0x200F, 0x2028, 0x2029].contains(s.value)
            || (0x202A...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value)
    }

    /// The parts cut to the width, then painted, so that no line can be too wide. Whatever a session, a process or
    /// the Mac is called, no control character of it reaches the terminal.
    private static func paint(_ parts: [Part], _ width: Int, _ screen: TopScreen) -> String {
        var out = "", left = width
        for part in parts where left > 0 {
            var text = String(String.UnicodeScalarView(part.text.unicodeScalars.map { unsafe($0) ? " " : $0 }))
            if screen.plain || screen.ascii { text = ascii(text) }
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
        let r = screen.readings
        let clock = DateFormatter()
        (clock.locale, clock.dateFormat) = (Locale(identifier: "en_US_POSIX"), "HH:mm")
        var time = clock.string(from: now)
        if let booted = r.booted { time += "  up " + age(booted.timeIntervalSince1970, now: now) }
        let title = split([("mtats  ", nil), (Bar.cut(Bar.clean(screen.host), max(4, width - time.count - 9)), dim)], [(time, dim)], width)
        func share(_ value: Double?) -> Part {
            guard let value else { return ("..", dim) }
            return ("\(Int((value * 100).rounded()))%", value >= 0.9 ? red : nil)
        }
        let blocks = Array("▁▂▃▄▅▆▇█")
        let bars = screen.ascii || screen.plain ? "" : String(r.history.map { blocks[min(7, Int($0 * 8))] })
        var cpu: [Part] = [("CPU ", dim), share(r.cpu)]
        var memory: [Part] = [("MEM ", dim), share(r.memoryUsed.flatMap { used in r.memoryTotal.map { Double(used) / Double($0) } })]
        if let used = r.memoryUsed, let total = r.memoryTotal { memory.append(("  \(gigabytes(used)) of \(Int(total >> 30)) GB", nil)) }
        if !bars.isEmpty, length(cpu) + bars.count + 4 + length(memory) <= width { cpu.append((" " + bars, nil)) }
        var disk: [Part] = [("DISK ", dim), ("..", dim)]
        if let free = r.diskFree {
            disk = [("DISK ", dim), (gigabytes(free) + " GB free", r.diskTotal.map { Double(free) < Double($0) * 0.1 } == true ? red : nil)]
        }
        var busy: [Part] = [("busiest", dim)]
        for app in r.busiest {
            let text = app.name == "nothing" && app.cpu == 0 ? "nothing" : Bar.cut(Bar.clean(app.name), 14) + " \(Int(app.cpu.rounded()))%"
            busy.append(((busy.count > 1 ? "   " : "  ") + text, nil))
        }
        if r.busiest.isEmpty { busy.append(("  ..", dim)) }
        return [title, cpu + [(String(repeating: " ", count: max(3, 20 - length(cpu))), nil)] + memory, disk, busy]
    }

    private static func counts(_ screen: TopScreen, width: Int) -> [Part] {
        let rows = screen.rows ?? []
        var parts: [Part] = []
        func add(_ state: AgentState, _ words: (Int) -> String, _ colour: String) {
            let n = rows.count { $0.state == state }
            guard n > 0 else { return }
            if !parts.isEmpty { parts.append(("   ", nil)) }
            parts.append((words(n), colour))
        }
        add(.needsYou, { "\($0) need\($0 == 1 ? "s" : "") you" }, "1;33")
        add(.working, { "\($0) working" }, "32")
        add(.idle, { "\($0) idle" }, dim)
        add(.running, { "\($0) running" }, dim)
        if parts.isEmpty { parts = [(screen.rows == nil ? "Reading the agents" : "No agents running", dim)] }
        guard let week = screen.week else { return parts }
        return split(parts, [("week ", dim), ("\(Int(week))%", week >= 90 ? red : nil)], width)
    }

    /// With more rows than `room`, the last ones go, which are the idle and then the working ones; those that need
    /// you only when nothing else is left.
    static func fold(_ rows: [AgentEntry], room: Int) -> (shown: [AgentEntry], folded: String?) {
        guard rows.count > room else { return (rows, nil) }
        let shown = rows.prefix(max(0, room - 1)), gone = rows.dropFirst(shown.count)
        let words = [(AgentState.needsYou, "need you"), (.working, "working"), (.idle, "idle")].compactMap { state, word in
            let n = gone.count { min($0.state, .idle) == state }
            return n > 0 ? "+\(n) \(word)" : nil
        }
        return (Array(shown), words.joined(separator: "  "))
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
        frame(screen, width: width, height: height, now: now).lines
    }

    /// The same, with how many sessions are among them: a folded one has no number to press.
    static func frame(_ screen: TopScreen, width: Int, height: Int?, now: Date) -> (lines: [String], rows: Int) {
        let aged = width >= 40, name = max(6, min(40, width - (aged ? 26 : 21)))
        func row(_ n: String, _ agent: String, _ state: Part, _ age: String) -> [Part] {
            [(pad(n, 2, right: true) + "  ", nil), (pad(agent, name) + " ", nil), (pad(state.text, 15), state.colour)]
                + (aged ? [(" " + pad(age, 4, right: true), nil)] : [])
        }
        var top = head(screen, width: width, now: now) + [[], counts(screen, width: width)]
        if let notice = screen.notice { top.append([(notice, dim)]) }
        let rows = screen.rows ?? []
        if !rows.isEmpty { top.append(row("#", "agent", ("state", nil), "age").map { Part($0.text, dim) }) }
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
        var body = shown.enumerated().map { i, a in
            let colour = [AgentState.needsYou: "1;33", .working: "32"][a.state] ?? dim
            // Only nine can be pressed.
            let parts = row(i < 9 ? "\(i + 1)" : "", Bar.clean(a.name), (words(a), colour), age(a.started ?? 0, now: now))
            return a.state >= .idle ? parts.map { Part($0.text, dim) } : parts
        }
        if let folded { body.append([("    " + folded, dim)]) }
        var all = top + body + stopped + foot
        // A very low screen loses the empty lines first, then the last ones.
        if let height, all.count > height { all.removeAll { $0.isEmpty } }
        return (all.prefix(height ?? all.count).map { paint($0, width, screen) }, shown.count)
    }
}
