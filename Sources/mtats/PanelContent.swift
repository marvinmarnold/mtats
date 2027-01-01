// SPDX-License-Identifier: MIT
import SwiftUI

/// What the panel shows and what its keys do, the same in the app's popover and in the helper's window.
final class PanelContent {
    let selection = PanelSelection()
    var shown: () -> [WidgetState] = { [] }
    private var inPanel: [WidgetState] { selection.only.compactMap { id in shown().first { $0.widget.id == id } } }

    /// Down and up choose among the rows that open something; Return and Enter press the chosen one.
    func key(_ code: UInt16) -> Bool {
        let links = PanelLayout.links(inPanel.map { ($0.widget.id, $0.rows) }, folded: selection.folded, showsStopped: selection.showsStopped)
        switch code {
        case 125, 126: selection.link = PanelSelection.step(links, from: selection.link, by: code == 125 ? 1 : -1)
        case 36, 76:
            guard let link = selection.link, links.contains(link) else { return false }
            selection.presses += 1
        default: return false
        }
        return true
    }

    func view(updates: UpdateReminder?, notice: String?, checkForUpdates: @escaping () -> Void, openSettings: @escaping () -> Void,
              quit: @escaping () -> Void, open: @escaping (URL, WidgetState) -> Void) -> AnyView {
        AnyView(PanelFrame(updates: updates, notice: notice, checkForUpdates: checkForUpdates, openSettings: openSettings, quit: quit, selection: selection) {
            ForEach(self.inPanel, id: \.widget.id) { state in
                Observed { PanelSection(title: state.widget.displayName, icon: state.widget.icon, rows: state.rows, graph: state.graph, id: state.widget.id, severity: state.label.severity) }
                    .environment(\.openURL, OpenURLAction { url in
                        open(url, state)
                        return .handled
                    })
            }
        })
    }
}
