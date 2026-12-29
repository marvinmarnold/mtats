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
            } else if index > 0, row.label.isEmpty, row.value.count <= 48, !row.value.hasSuffix("."), !row.value.hasSuffix("…"),
                      next.map({ !$0.label.isEmpty }) == true {
                parts.append(.heading(row.value))
            } else {
                parts.append(.row(row))
            }
        }
        endRun()
        return parts
    }

    /// "Core" for a bar labelled "Core 7".
    private static func numberedStem(_ row: Row) -> String? {
        guard row.fraction != nil, row.link == nil, row.label.last?.isNumber == true else { return nil }
        return String(row.label.reversed().drop(while: \.isNumber).reversed())
    }

    static func isStopped(_ row: Row) -> Bool { row.link != nil && row.value.hasPrefix("stopped") }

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
