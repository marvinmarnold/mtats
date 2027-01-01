// SPDX-License-Identifier: MIT
// Which terminal tab shows an agent, from the titles and folders of a terminal that tells no tty (Ghostty).
import Foundation

public struct TerminalTab: Equatable, Sendable {
    public var id, title, folder: String
    public init(id: String, title: String, folder: String) { (self.id, self.title, self.folder) = (id, title, folder) }
}

public enum TabMatch {
    public struct Choice: Equatable, Sendable {
        public var id: String
        /// Another tab matched just as well.
        public var ambiguous: Bool
        public init(_ id: String, ambiguous: Bool = false) { (self.id, self.ambiguous) = (id, ambiguous) }
    }

    /// A title without the status glyph Claude Code puts before it, and whether it had one.
    static func bare(_ title: String) -> (text: String, glyph: Bool) {
        let parts = title.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 1, let c = parts[0].first, !c.isLetter, !c.isNumber, !"~/".contains(c)
        else { return (title.trimmingCharacters(in: .whitespaces), false) }
        return (parts[1].trimmingCharacters(in: .whitespaces), true)
    }

    /// The tabs as the script for Ghostty writes them: U+001F ends a field, U+001E a tab.
    public static func tabs(_ list: String) -> [TerminalTab] {
        list.split(separator: "\u{1E}").compactMap {
            let f = $0.split(separator: "\u{1F}", omittingEmptySubsequences: false).map { $0 == "missing value" ? "" : String($0) }
            return f.count == 3 ? TerminalTab(id: f[0], title: f[1], folder: f[2]) : nil
        }
    }

    private static func path(_ p: String) -> String { (p as NSString).standardizingPath }

    /// For an agent of another tool, which gives its tab no name: a tab in its folder whose title names the tool,
    /// or else the only tab in that folder.
    public static func choose(_ tabs: [TerminalTab], folder: String, words: [String]) -> Choice? {
        let here = tabs.filter { path($0.folder) == path(folder) }
        let named = here.filter { tab in words.contains { tab.title.lowercased().contains($0) } }
        if let first = named.first { return Choice(first.id, ambiguous: named.count > 1) }
        return here.count == 1 ? Choice(here[0].id) : nil
    }

    /// A title that is the session's name beats one cut short; the folder only decides between equals. With no
    /// title to go by, the folder alone counts for a claude tab, and only when nothing else could be meant.
    public static func choose(_ tabs: [TerminalTab], name: String?, folder: String?, folderAlone: Bool) -> Choice? {
        let here = folder.map(path)
        let scored = tabs.map { tab -> (id: String, score: Int, glyph: Bool, sameFolder: Bool) in
            let (title, glyph) = bare(tab.title), same = here == path(tab.folder)
            var score = 0
            if let name, !name.isEmpty {
                let cut = title.hasSuffix("…") || title.hasSuffix("...")
                let stem = title.replacingOccurrences(of: "(…|\\.\\.\\.)$", with: "", options: .regularExpression)
                if title == name { score = 4 } else if name.hasPrefix(stem), stem.count >= (cut ? 8 : 16) { score = 2 }
            }
            return (tab.id, score > 0 && same ? score + 1 : score, glyph, same)
        }
        if let top = scored.map(\.score).max(), top > 0 {
            let best = scored.filter { $0.score == top }
            return Choice(best[0].id, ambiguous: best.count > 1)
        }
        let inFolder = scored.filter { $0.glyph && $0.sameFolder }
        return folderAlone && inFolder.count == 1 ? Choice(inFolder[0].id) : nil
    }
}
