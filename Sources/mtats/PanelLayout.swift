// SPDX-License-Identifier: MIT
import MTatsPluginKit

/// What a section draws for its rows. It is worked out from the rows alone, so a widget says nothing more.
enum PanelPart: Equatable {
    case row(Row)
    /// Numbered bars, such as one for each core: drawn side by side as thin columns.
    case columns([Row])
    case heading(String)
    /// Live agents that neither work nor wait for the person, folded behind their number.
    case quiet([Row])
    /// Agents that no longer run, folded behind their number.
    case stopped([Row])
    /// Yesterday's share of each project and the note under them, folded behind their heading.
    case byProject([Row])
}

enum PanelLayout {
    /// The fewest numbered bars that are drawn as columns.
    static let columnsFrom = 4
    /// The heading the agents widget writes over yesterday's projects; the next note ends the list.
    static let byProject = "Yesterday by project"

    /// The note the agents widget writes over its quiet ones; the next note ends the list.
    static let quietNote = "Quiet"

    static func quiet(_ rows: [Row]) -> [Row] {
        Array(rows.drop { !($0.label.isEmpty && $0.value == quietNote) }.dropFirst().prefix { !$0.label.isEmpty })
    }

    static func parts(_ rows: [Row]) -> [PanelPart] {
        var parts: [PanelPart] = [], run: [Row] = []
        func endRun() {
            parts += run.count < columnsFrom ? run.map(PanelPart.row) : [.columns(run)]
            run = []
        }
        let stopped = rows.filter(isStopped)
        var folded: [Row]?
        let quiet = quiet(rows)
        for (index, row) in rows.enumerated() {
            if !quiet.isEmpty, quiet.contains(row) { continue }
            if folded != nil {
                folded?.append(row)
                if row.label.isEmpty { parts.append(.byProject(folded ?? [])); folded = nil }
                continue
            }
            if row.label.isEmpty, row.value == byProject { endRun(); folded = []; continue }
            if row.label.isEmpty, row.value == quietNote, !quiet.isEmpty { endRun(); parts.append(.quiet(quiet)); continue }
            if let stem = numberedStem(row) {
                if run.last.flatMap(numberedStem) != stem { endRun() }
                run.append(row)
                continue
            }
            endRun()
            let next = index + 1 < rows.count ? rows[index + 1] : nil
            if isStopped(row) {
                if row == stopped.first { parts.append(.stopped(stopped)) }
            } else if row.label.isEmpty, let next, isStopped(next) {
                continue // the note over the stopped ones: their number stands for it
            } else if index > 0, row.label.isEmpty, row.value.count <= 48, !row.value.contains(where: { $0.isNumber || ".…".contains($0) }),
                      next.map({ !$0.label.isEmpty }) == true {
                parts.append(.heading(row.value))
            } else {
                parts.append(.row(row))
            }
        }
        endRun()
        if let folded { parts.append(.byProject(folded)) }
        // The columns stand under the section's first figure, however far down the widget put its bars.
        if let at = parts.firstIndex(where: { if case .columns = $0 { return true } else { return false } }), at > 1 {
            parts.insert(parts.remove(at: at), at: 1)
        }
        // A headed list ends with its note and goes last, so that no other figure reads as one of its entries.
        if let from = parts.firstIndex(where: { if case .heading = $0 { return true } else { return false } }),
           let to = parts[from...].firstIndex(where: { if case .row(let row) = $0 { return row.label.isEmpty } else { return false } }) {
            let list = parts[from...to]
            parts.removeSubrange(from...to)
            parts += list
        }
        return parts
    }

    /// "Core" for a bar labelled "Core 7".
    private static func numberedStem(_ row: Row) -> String? {
        guard row.fraction != nil, row.link == nil, row.label.last?.isNumber == true else { return nil }
        return String(row.label.reversed().drop(while: \.isNumber).reversed())
    }

    static func isStopped(_ row: Row) -> Bool { row.link != nil && row.value.hasPrefix("stopped") }

    /// Names that stay with their rows while others come and go: equal keys are told apart by their turn.
    static func identified<T>(_ items: [T], key: (T) -> String) -> [(id: String, item: T)] {
        var seen: [String: Int] = [:]
        return items.map {
            let name = key($0)
            seen[name, default: 0] += 1
            return ("\(name)\u{1}\(seen[name]!)", $0)
        }
    }

    /// A note's words change as it counts, so notes are known by their turn alone.
    static func key(_ part: PanelPart) -> String {
        switch part {
        case .row(let row): return row.link ?? row.label
        case .columns: return "\u{2}columns"
        case .heading(let text): return "\u{2}" + text
        case .quiet: return "\u{2}quiet"
        case .stopped: return "\u{2}stopped"
        case .byProject: return "\u{2}byProject"
        }
    }

    /// The note of the agents widget that the week will not last. It colours the week's number and its bar.
    static func runsOut(_ rows: [Row]) -> Bool { rows.contains { $0.label.isEmpty && $0.value.hasSuffix("runs out before it resets.") } }

    /// Why a folded section must say something: an agent in it needs the person, or its widget is at a warning level.
    static func attention(_ rows: [Row], severity: Severity) -> String? {
        if rows.contains(where: { $0.link != nil && $0.value.hasPrefix("needs you") }) { return "needs you" }
        return severity == .normal ? nil : severity.rawValue
    }

    /// The links that the arrow keys go through: those on screen.
    static func links(_ sections: [(id: String, rows: [Row])], folded: Set<String>, showsStopped: Bool,
                      showsQuiet: Bool = false) -> [String] {
        sections.filter { !folded.contains($0.id) }.flatMap { section in
            let hidden = showsQuiet ? [] : quiet(section.rows)
            return section.rows.filter { (showsStopped || !isStopped($0)) && !hidden.contains($0) }
        }
            .compactMap(\.link).filter { $0.hasPrefix("mtats:") }
    }

}
