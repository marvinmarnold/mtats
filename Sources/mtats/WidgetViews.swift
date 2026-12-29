// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import SwiftUI

// Everything the host draws, from plain values, so that a test draws it with no store.
extension Severity { var color: Color { self == .critical ? .red : self == .warning ? .orange : .primary } }

/// An icon by name: one of the host's own, or a system symbol's. A name that cannot be drawn takes no room.
struct WidgetIcon: View {
    let name: String?
    var side: CGFloat = 13 // of a drawn glyph; a system symbol takes its size from the font
    var body: some View {
        if name == "mtats.gpu" {
            // SF Symbols has no graphics-card glyph (`cpu` and `memorychip` exist, `gpu` doesn't), so this draws
            // one: a card with a fan and a mounting bracket. Strokes use the foreground style, so it tints and
            // scales with the surrounding text like a symbol would.
            Canvas { ctx, size in
                let u = min(size.width, size.height) / 16
                let stroke = StrokeStyle(lineWidth: 1.15 * u, lineCap: .round, lineJoin: .round)
                let ink = GraphicsContext.Shading.foreground
                ctx.stroke(Path(roundedRect: CGRect(x: 1 * u, y: 3.5 * u, width: 14 * u, height: 8 * u), cornerRadius: 1.5 * u), with: ink, style: stroke)
                ctx.stroke(Path(ellipseIn: CGRect(x: 6.2 * u, y: 5.2 * u, width: 4.6 * u, height: 4.6 * u)), with: ink, style: stroke)
                ctx.fill(Path(ellipseIn: CGRect(x: 7.7 * u, y: 6.7 * u, width: 1.6 * u, height: 1.6 * u)), with: ink)
                ctx.stroke(Path { $0.move(to: CGPoint(x: 3 * u, y: 11.5 * u)); $0.addLine(to: CGPoint(x: 3 * u, y: 14 * u)) }, with: ink, style: stroke)
                ctx.stroke(Path { $0.move(to: CGPoint(x: 5 * u, y: 13.5 * u)); $0.addLine(to: CGPoint(x: 13 * u, y: 13.5 * u)) }, with: ink,
                           style: StrokeStyle(lineWidth: 1.1 * u, lineCap: .round, dash: [1.2 * u, 1.4 * u]))
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
        } else if name == "mtats.down" || name == "mtats.up" {
            Image(systemName: name == "mtats.up" ? "arrow.up" : "arrow.down").foregroundStyle(name == "mtats.up" ? .orange : .blue)
                .frame(width: 8)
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
            VStack(alignment: .leading, spacing: 0) {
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

/// The one panel: the update row, every widget's section and the footer. It scrolls when it would not fit on the lowest display.
struct PanelFrame<Content: View>: View {
    let updates: UpdateControls?
    var notice: String? = nil
    let checkForUpdates, openSettings, quit: () -> Void
    var maxHeight = (NSScreen.screens.map(\.visibleFrame.height).min() ?? 800) - 80
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            if let updates { UpdateRow(reminder: updates.reminder, show: checkForUpdates).padding(.vertical, 6) }
            if let notice { Text(notice).font(.system(size: 11)).padding(.horizontal, 12).padding(.vertical, 6).frame(width: 260, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
            ScrollView { VStack(spacing: 0, content: content) }.scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                Button("Settings…", action: openSettings)
                Spacer()
                if updates != nil { Button("Check for Updates…", action: checkForUpdates) }
                Spacer()
                Button("Quit", action: quit)
            }.buttonStyle(.link).padding(.horizontal, 12).padding(.vertical, 6)
        }.frame(maxHeight: maxHeight)
    }
}

/// One widget in the panel: its title and its rows.
struct PanelSection: View {
    let title: String
    let icon: String?
    let rows: [Row]
    var body: some View {
        HStack(spacing: 6) { WidgetIcon(name: icon, side: 15); Text(title); Spacer() }
            .font(.headline).padding([.horizontal, .top], 12)
        PanelRows(rows: rows)
    }
}

struct PanelRows: View {
    @Environment(\.openURL) private var openURL
    let rows: [Row]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.prefix(64).enumerated()), id: \.offset) { _, row in
                if let url = row.link.flatMap(URL.init(string:)), url.scheme == "mtats" {
                    LinkedRow(row: row) { openURL(url) }
                } else if row.label.isEmpty {
                    Text(row.value).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } else {
                    RowLine(row: row).textSelection(.enabled)
                }
            }
        }
        .font(.system(size: 11)).padding(12)
        .frame(width: 260, alignment: .leading)
    }
}

private struct RowLine: View {
    let row: Row
    var body: some View {
        HStack(spacing: 8) {
            Text(row.label).frame(minWidth: 52, alignment: .leading)
            if let held = row.fraction.map({ min(max($0, 0), 1) }) {
                ProgressView(value: held).tint(Severity(fraction: held).color)
            } else {
                Spacer()
            }
            Text(row.value).monospacedDigit().frame(minWidth: 36, alignment: .trailing)
        }
    }
}

/// A row that opens something: a button, so that the keyboard and VoiceOver reach it.
private struct LinkedRow: View {
    let row: Row
    let act: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: act) {
            RowLine(row: row).padding(.horizontal, 4).padding(.vertical, 2).contentShape(Rectangle())
                .background(Color.primary.opacity(hovering ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -4).padding(.vertical, -2)
        .onHover { hovering = $0 }
        .accessibilityLabel("Open \(row.label), \(row.value)")
    }
}
