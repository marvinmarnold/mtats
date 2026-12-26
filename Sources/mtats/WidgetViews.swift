// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import SwiftUI

// Everything the host draws, from plain values, so that a test draws it with no store.
extension Severity { var color: Color { self == .critical ? .red : self == .warning ? .orange : .primary } }

/// An icon by name: one of the host's own, or a system symbol's. A name that cannot be drawn takes no room.
struct WidgetIcon: View {
    let name: String?
    var body: some View {
        if name == "mtats.down" || name == "mtats.up" {
            Image(systemName: name == "mtats.up" ? "arrow.up" : "arrow.down").foregroundStyle(name == "mtats.up" ? .orange : .blue)
        } else if let name, NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            Image(systemName: name)
        }
    }
}

/// The menu bar label: one line, or two smaller ones.
struct WidgetLabel: View {
    let icon: String?
    let lines: [Line]
    let severity: Severity
    var body: some View {
        let shown = Array(lines.prefix(2))
        HStack(spacing: shown.isEmpty ? 0 : 3) {
            if !shown.contains(where: { $0.icon != nil }) { WidgetIcon(name: icon) }
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(shown.indices, id: \.self) { index in
                    HStack(spacing: 2) {
                        WidgetIcon(name: shown[index].icon)
                        Text(shown[index].text).frame(minWidth: shown.count == 1 ? 34 : nil, alignment: .trailing)
                    }
                }
            }
        }
        .monospacedDigit()
        .font(.system(size: shown.count > 1 ? 9 : 11, weight: .medium))
        .foregroundStyle(severity.color)
    }
}

/// The frame of every dropdown: title, the update row, the content and the way to Settings.
struct PanelFrame<Content: View>: View {
    /// nil for a widget that draws its own title.
    var title: (name: String, icon: String?)?
    let updates: UpdateControls?
    let openSettings: () -> Void
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            if let title {
                HStack(spacing: 6) { WidgetIcon(name: title.icon); Text(title.name); Spacer() }
                    .font(.headline).padding([.horizontal, .top], 12)
            }
            if let updates { UpdateRow(controls: updates, reminder: updates.reminder).padding(.vertical, 6) }
            content()
            Divider()
            HStack { Button("Settings…", action: openSettings).buttonStyle(.link); Spacer() }
                .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }
}

struct PanelRows: View {
    let rows: [Row]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.prefix(64).enumerated()), id: \.offset) { _, row in
                if row.label.isEmpty {
                    Text(row.value).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 8) {
                        Text(row.label).frame(minWidth: 52, alignment: .leading)
                        if let held = row.fraction.map({ min(max($0, 0), 1) }) {
                            ProgressView(value: held).tint(Severity(fraction: held).color)
                        } else {
                            Spacer()
                        }
                        Text(row.value).monospacedDigit().textSelection(.enabled).frame(minWidth: 36, alignment: .trailing)
                    }
                }
            }
        }
        .font(.system(size: 11)).padding(12)
        .frame(width: 260, alignment: .leading)
    }
}
