// SPDX-License-Identifier: MIT
import MTatsPluginKit

/// What a section draws for its rows. It is worked out from the rows alone, so a widget says nothing more.
enum PanelPart: Equatable {
    case row(Row)
    /// Numbered bars, such as one for each core: drawn side by side as thin columns.
    case columns([Row])
    case heading(String)
    /// Agents that no longer run, folded behind their number.
    case stopped([Row])
}

enum PanelLayout {
    /// The fewest numbered bars that are drawn as columns.
    static let columnsFrom = 4

    static func parts(_ rows: [Row]) -> [PanelPart] {
        var parts: [PanelPart] = [], run: [Row] = []
        func endRun() {
            parts += run.count < columnsFrom ? run.map(PanelPart.row) : [.columns(run)]
            run = []
        }
        let stopped = rows.filter(isStopped)
        for (index, row) in rows.enumerated() {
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
        case .stopped: return "\u{2}stopped"
        }
    }

    /// Why a folded section must say something: an agent in it needs the person, or its widget is at a warning level.
    static func attention(_ rows: [Row], severity: Severity) -> String? {
        if rows.contains(where: { $0.link != nil && $0.value.hasPrefix("needs you") }) { return "needs you" }
        return severity == .normal ? nil : severity.rawValue
    }

    /// Where a bar gets its tick, 0 to 1: a value that ends in ", on track 3%" says it, so that the kit's `Row`
    /// and the plugins built against it stay as they are.
    static func mark(_ value: String) -> Double? {
        guard value.hasSuffix("%"), let words = value.range(of: ", on track "),
              let percent = Double(value[words.upperBound...].dropLast()), percent >= 0, percent <= 100 else { return nil }
        return percent / 100
    }

    /// The links that the arrow keys go through: those on screen.
    static func links(_ sections: [(id: String, rows: [Row])], folded: Set<String>, showsStopped: Bool) -> [String] {
        sections.filter { !folded.contains($0.id) }.flatMap(\.rows).filter { showsStopped || !isStopped($0) }
            .compactMap(\.link).filter { $0.hasPrefix("mtats:") }
    }

    /// Where the panel opens for a pressed item: at the widget of an item of its own, which is then unfolded, and
    /// at the first section for the one item for all, which unfolds nothing.
    static func opening(item: [String], all: [String]) -> (at: String?, unfold: String?) {
        item.count == 1 && all.count > 1 ? (item[0], item[0]) : (all.first, all.count == 1 ? all.first : nil)
    }
}
