// SPDX-License-Identifier: MIT
// The strip of `mtats-agent term`: which sessions it lists, their numbers, and what fits in the width.
// Nothing is read here; the caller hands over the sessions and the tmux windows.
import AgentsCore
import Foundation

/// A session as the list of agents knows it.
public struct TermAgent: Sendable {
    public var tool, key, name: String
    public var cwd, job: String?
    public var pid: Int32?
    public var started: Double
    public var state: AgentState
    public var subtasks: Int
    /// Listed, but no process runs.
    public var stopped = false
    /// The words of the list, for one that is at its prompt.
    public var says: String?
    public init(tool: String = "claude", key: String, name: String, cwd: String? = nil, job: String? = nil, pid: Int32? = nil,
                started: Double = 0, state: AgentState = .idle, subtasks: Int = 0) {
        (self.tool, self.key, self.name, self.cwd, self.job, self.pid) = (tool, key, name, cwd, job, pid)
        (self.started, self.state, self.subtasks) = (started, state, subtasks)
    }
}

/// A tmux window of mtats term. `tool` is what it was opened for, `job` the background session it is attached to.
public struct TermWindow: Sendable {
    public var id: String
    public var index: Int
    public var pid: Int32
    public var tool, name: String
    public var cwd, job: String?
    public var started: Double
    public var bell: Bool
    public init(id: String, index: Int, pid: Int32, tool: String = "shell", name: String = "shell", cwd: String? = nil,
                job: String? = nil, started: Double = 0, bell: Bool = false) {
        (self.id, self.index, self.pid, self.tool, self.name) = (id, index, pid, tool, name)
        (self.cwd, self.job, self.started, self.bell) = (cwd, job, started, bell)
    }
}

public struct TermItem: Codable, Equatable, Sendable {
    public var key, tool, name, folder: String
    public var cwd, job, window: String?
    public var windowIndex: Int?
    public var started: Double
    public var state: AgentState
    public var subtasks: Int
    public var number = 0
    public var stopped: Bool?
    public var says: String?
    /// It runs in another terminal: it can be seen but not shown here.
    public var elsewhere: Bool { window == nil && job == nil }

    public var stateWords: String {
        var words = stopped == true ? "stopped" : state == .idle ? says ?? state.word : state.word
        if subtasks > 0 { words += ", \(subtasks) subtask" + (subtasks == 1 ? "" : "s") }
        return words
    }
}

public struct TermSlot: Codable, Equatable, Sendable {
    public var number: Int
    public var name, folder: String
    public var seen: Double
    public init(number: Int, name: String, folder: String, seen: Double) {
        (self.number, self.name, self.folder, self.seen) = (number, name, folder, seen)
    }
}

/// A part of the strip. `target` is what a click on it does: an item's number, "list" or "new".
public struct TermSegment: Equatable, Sendable {
    public var text: String
    public var target: String
    public var item: TermItem?
}

public enum Term {
    /// One entry for each session: a window with the agent inside it, a background session (with its window
    /// once it was opened), or a session in another terminal. A window with nothing known inside stands for itself.
    public static func merge(agents: [TermAgent], windows: [TermWindow], parent: (Int32) -> Int32?) -> [TermItem] {
        var byPID: [Int32: TermWindow] = [:]
        for w in windows { byPID[w.pid] = w }
        var taken = Set<String>()
        var out: [TermItem] = agents.map { a in
            var window = a.job.flatMap { job in windows.first { $0.job == job && !taken.contains($0.id) } }
            var at = a.pid ?? 0, hops = 0
            while window == nil, a.job == nil, at > 1, hops < 24 {
                window = byPID[at].flatMap { taken.contains($0.id) || $0.job != nil ? nil : $0 }
                (at, hops) = (parent(at) ?? 0, hops + 1)
            }
            if let window { taken.insert(window.id) }
            var item = TermItem(key: a.key, tool: a.tool, name: a.name, folder: folderName(a.cwd), cwd: a.cwd, job: a.job,
                            window: window?.id, windowIndex: window?.index,
                            started: a.started > 0 ? a.started : window?.started ?? 0,
                            state: window?.bell == true ? .needsYou : a.state, subtasks: a.subtasks)
            (item.stopped, item.says) = (a.stopped && window == nil ? true : nil, a.says)
            return item
        }
        for w in windows where !taken.contains(w.id) {
            out.append(TermItem(key: w.job.map { "job-" + $0 } ?? "window-" + w.id, tool: w.tool, name: w.name,
                                folder: folderName(w.cwd), cwd: w.cwd, job: w.job, window: w.id, windowIndex: w.index,
                                started: w.started, state: w.bell ? .needsYou : .running, subtasks: 0))
        }
        return out
    }

    /// Numbers follow the start time and then never move. A new session gets the next one up to 9, after that
    /// the lowest free one. A session that changed its id (`/bg`) keeps its number: same name, same folder.
    public static func number(_ items: [TermItem], book: [String: TermSlot], now: Double) -> ([TermItem], [String: TermSlot]) {
        let present = Set(items.map(\.key))
        var book = book.filter { present.contains($0.key) || now - $0.value.seen < 600 }
        var out = items.sorted { ($0.started, $0.key) < ($1.started, $1.key) }
        for i in out.indices {
            let item = out[i]
            var number = book[item.key]?.number
            if number == nil, let old = book.filter({ !present.contains($0.key) && $0.value.name == item.name && $0.value.folder == item.folder })
                .min(by: { $0.value.number < $1.value.number }) {
                number = old.value.number
                book[old.key] = nil
            }
            if number == nil {
                let used = Set(book.values.map(\.number))
                let next = (used.max() ?? 0) + 1
                number = next <= 9 ? next : (1...).first { !used.contains($0) }!
            }
            out[i].number = number!
            book[item.key] = TermSlot(number: number!, name: item.name, folder: item.folder, seen: now)
        }
        return (out.sorted { $0.number < $1.number }, book)
    }

    /// The next one after `current` that needs you, around the strip. Only ones that can be shown here.
    public static func nextNeedingYou(_ items: [TermItem], after current: Int) -> TermItem? {
        let waiting = items.filter { $0.state == .needsYou && !$0.elsewhere && $0.number != current }.sorted { $0.number < $1.number }
        return waiting.first { $0.number > current } ?? waiting.first
    }

    /// What fits in `width` columns. Quiet ones are counted first, then words are shortened, then working
    /// ones are counted, and those that need you last. The one on screen always keeps its name.
    public static func fold(_ items: [TermItem], current: Int, width: Int) -> [TermSegment] {
        let items = items.sorted { $0.number < $1.number }
        var folded = Set<Int>(), level = 0
        func text(_ i: TermItem) -> String {
            let name = Bar.cut(Bar.clean(i.name), [18, 18, 10, 6, 4][level])
            var mark = ""
            switch i.state {
            case .needsYou: mark = level == 0 ? " ! needs you" : " !"
            case .working:
                mark = " *"
                if level == 0, i.subtasks > 0 { mark += " \(i.subtasks) subtask" + (i.subtasks == 1 ? "" : "s") }
            default: break
            }
            return "\(i.number) \(name)\(mark)"
        }
        func segments() -> [TermSegment] {
            var out = items.filter { !folded.contains($0.number) }.map { TermSegment(text: text($0), target: "\($0.number)", item: $0) }
            let hidden = items.filter { folded.contains($0.number) }
            for (state, word) in [(AgentState.needsYou, "!"), (.working, "*"), (.idle, "quiet")] {
                let n = hidden.filter { min($0.state, .idle) == state }.count
                if n > 0 { out.append(TermSegment(text: state == .idle ? "+\(n) quiet" : "+\(n) \(word)", target: "list")) }
            }
            out.append(TermSegment(text: "+ new", target: "new"))
            return out
        }
        func fits() -> Bool { Bar.width(line(segments())) <= width }
        // Highest numbers go first, sessions of other terminals before those that can be shown here.
        func foldOne(_ match: (TermItem) -> Bool) -> Bool {
            let open = items.filter { !folded.contains($0.number) && $0.number != current && match($0) }
            guard let gone = open.max(by: { ($0.elsewhere ? 1 : 0, $0.number) < ($1.elsewhere ? 1 : 0, $1.number) }) else { return false }
            folded.insert(gone.number)
            return true
        }
        while !fits() {
            if foldOne({ $0.state >= .idle }) { continue }
            if level < 2 { level += 1; continue }
            if level < 3 { level += 1; continue }
            if foldOne({ $0.state == .working }) { continue }
            if level < 4 { level += 1; continue }
            if foldOne({ _ in true }) { continue }
            break
        }
        return segments()
    }

    /// The strip as plain text, with the columns between the parts that `tmux` draws.
    public static func line(_ segments: [TermSegment]) -> String {
        " " + segments.map(\.text).joined(separator: "  ")
    }

    /// The same as a tmux status format. Which one is on screen is left to tmux, so it follows a switch at once.
    public static func format(_ segments: [TermSegment], colour: Bool) -> String {
        func safe(_ s: String) -> String { s.replacingOccurrences(of: "#", with: "##").replacingOccurrences(of: "%", with: "%%") }
        var out = "#[align=left] "
        for (n, s) in segments.enumerated() {
            if n > 0 { out += "  " }
            var style = ""
            if let i = s.item {
                if i.elsewhere || i.state >= .idle { style = i.elsewhere ? "#[dim]" : "" }
                if colour, !i.elsewhere, i.state == .needsYou { style = "#[fg=yellow]#[bold]" }
                if colour, !i.elsewhere, i.state == .working { style = "#[fg=green]" }
            } else if s.target == "list" {
                style = "#[dim]"
            }
            if let index = s.item?.windowIndex, let window = s.item?.window {
                out += "#[range=window|\(index)]\(style)#{?#{==:#{window_id},\(window)},#[reverse],}"
            } else {
                out += "#[range=user|\(s.target)]\(style)"
            }
            out += safe(s.text) + "#[default]#[norange]"
        }
        return out
    }
}
