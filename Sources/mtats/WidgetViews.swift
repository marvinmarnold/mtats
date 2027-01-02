// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import SwiftUI

// Everything the host draws, from plain values, so that a test draws it with no store.
extension Severity { var color: Color { self == .critical ? .red : self == .warning ? .orange : .primary } }
/// Somebody waits for the person: yellow, which a busy load's orange is not. The system's own yellow is too pale to read on a light background.
extension NSColor { static let needsYou = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemYellow : NSColor(srgbRed: 0.65, green: 0.48, blue: 0, alpha: 1) } }

/// A widget's icon by name: one of the host's own glyphs, or a system symbol's. A name that cannot be drawn takes no room.
struct WidgetIcon: View {
    let name: String?
    var side: CGFloat = 13 // of a drawn glyph; a system symbol takes its size from the font
    var body: some View {
        if name == "mtats.gpu" {
            Image(nsImage: GPUGlyph.image(side: side)).accessibilityHidden(true)
        } else if let name, NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            Image(systemName: name)
        }
    }
}

/// The panel's one grid: its width, its margin, and where the labels of the bars and the values end.
enum Grid { static let width: CGFloat = 280, margin: CGFloat = 12, label: CGFloat = 72, name: CGFloat = 96, value: CGFloat = 40 }

/// The menu bar label of one widget, one line or two smaller ones: measured once, then drawn by AppKit as often as asked.
struct WidgetLabel {
    private enum Piece {
        case text(NSAttributedString), symbol(NSImage, NSColor), load(BarLook, [Double], NSColor)
    }
    private var pieces: [(piece: Piece, frame: CGRect)] = []
    private(set) var size = CGSize.zero
    /// What VoiceOver says after the widget's name.
    let spokenValue: String, waiting: String? // waiting: a first line's mark "● 2" in words, for the tooltip and VoiceOver
    private(set) var markEnd: CGFloat? // where that mark ends: a press up to here is a press on it

    init(icon: String?, lines: [Line], severity: Severity, spoken: String = "", look: BarLook = .text, loads: [Double] = [], runsOut: Bool = false) {
        let shown = Array(lines.prefix(2))
        let mark = "^● [0-9]+ *"
        waiting = shown.first.flatMap { line in line.text.range(of: mark, options: .regularExpression).map { let n = line.text[$0].filter(\.isNumber); return "\(n) need\(n == "1" ? "s" : "") you" } }
        spokenValue = (waiting.map { $0 + ", " } ?? "") + shown.map { line in
            (line.icon == "mtats.down" ? "download " : line.icon == "mtats.up" ? "upload " : "") + line.text.replacingOccurrences(of: mark, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }.joined(separator: ", ") + (severity == .normal ? "" : ", needs attention") + (spoken.isEmpty ? "" : ", " + spoken)
        let color: NSColor = severity == .critical ? .systemRed : waiting != nil ? .labelColor : severity == .warning ? .systemOrange : .labelColor
        let points: CGFloat = shown.count > 1 ? 9 : 11
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: points, weight: .medium), .foregroundColor: color]
        // An icon as a piece of its own size; a name that cannot be drawn takes no room.
        func image(_ name: String?) -> (Piece, CGSize)? {
            guard let name else { return nil }
            if name == "mtats.gpu" { return (.symbol(GPUGlyph.image(side: 13), color), CGSize(width: 13, height: 13)) }
            let arrow = name == "mtats.down" || name == "mtats.up"
            guard let symbol = BarSymbols.image(arrow ? (name == "mtats.up" ? "arrow.up" : "arrow.down") : name, points: points) else { return nil }
            let ink: NSColor = name == "mtats.up" ? .systemOrange : name == "mtats.down" ? .systemBlue : color
            return (.symbol(symbol, ink), CGSize(width: arrow ? 8 : symbol.size.width, height: symbol.size.height))
        }
        // The column of lines, or the drawing of the load, as pieces with their places inside it.
        var content: [(Piece, CGRect)] = [], inner = CGSize.zero
        if look != .text {
            inner = CGSize(width: look == .bar ? 7 : 24, height: 15)
            content = [(.load(look, loads, color), CGRect(origin: .zero, size: inner))]
        } else {
            for line in shown {
                // One figure holds the room of two digits and stands in its middle; "100%" is set narrow to fit it, so nothing beside it moves. A dash takes only its own room.
                let one = shown.count == 1, text = (one ? line.text.trimmingCharacters(in: .whitespaces) : line.text) as NSString
                var own = attributes
                if one, text == "100%" { own[.font] = NSFont.systemFont(ofSize: points, weight: .medium, width: .condensed) }
                let measured = text.size(withAttributes: own)
                let room = one && line.text.contains(where: \.isNumber) ? ("99%" as NSString).size(withAttributes: attributes).width : 0
                let lineSize = CGSize(width: max(measured.width, room), height: measured.height)
                let sign = image(line.icon)
                let row = max(lineSize.height, sign?.1.height ?? 0)
                var x: CGFloat = 0
                if let (piece, side) = sign {
                    content.append((piece, CGRect(x: 0, y: inner.height + (row - side.height) / 2, width: side.width, height: side.height)))
                    x = side.width + 1
                }
                let styled = NSMutableAttributedString(string: text as String, attributes: own)
                if waiting != nil, severity != .critical, case let sign = text.range(of: "^● [0-9]+", options: .regularExpression), sign.location != NSNotFound { styled.addAttribute(.foregroundColor, value: NSColor.needsYou, range: sign); markEnd = x + styled.attributedSubstring(from: NSRange(location: 0, length: NSMaxRange(sign))).size().width }
                if runsOut, case let number = text.range(of: "[0-9]+%", options: .regularExpression), number.location != NSNotFound { styled.addAttribute(.foregroundColor, value: NSColor.needsYou, range: number) }
                content.append((.text(styled), CGRect(x: x + (lineSize.width - measured.width) / (one ? 2 : 1), y: inner.height + (row - measured.height) / 2,
                                                               width: measured.width, height: measured.height)))
                inner = CGSize(width: max(inner.width, x + lineSize.width), height: inner.height + row)
            }
        }
        let lead = look != .text || !shown.contains(where: { $0.icon != nil }) ? image(icon) : nil
        var x: CGFloat = 0
        size.height = max(inner.height, lead?.1.height ?? 0)
        if let (piece, side) = lead {
            pieces.append((piece, CGRect(x: 0, y: (size.height - side.height) / 2, width: side.width, height: side.height)))
            x = side.width + (content.isEmpty ? 0 : 2)
        }
        markEnd = markEnd.map { $0 + x }
        pieces += content.map { ($0.0, $0.1.offsetBy(dx: x, dy: (size.height - inner.height) / 2)) }
        size.width = x + inner.width
    }

    /// Into a view whose y grows downwards, with the label's top left corner at `origin`.
    func draw(at origin: CGPoint, scale: CGFloat) {
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        for (piece, frame) in pieces {
            var rect = frame.offsetBy(dx: origin.x, dy: origin.y)
            rect.origin = CGPoint(x: snap(rect.minX), y: snap(rect.minY))
            switch piece {
            case .text(let text): text.draw(at: rect.origin)
            case .symbol(let image, let color):
                // Centred in its frame, which is narrower than the image for an arrow.
                Self.tint(image, color, in: CGRect(x: snap(rect.midX - image.size.width / 2), y: rect.minY, width: image.size.width, height: image.size.height))
            case .load(let look, let loads, let color):
                let columns = look == .bar ? 1 : 24
                color.set()
                let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
                outline.lineWidth = 0.5
                outline.stroke()
                let width = rect.width / CGFloat(columns)
                for (index, load) in loads.suffix(columns).enumerated() {
                    let height = rect.height * CGFloat(load)
                    let x = rect.maxX - CGFloat(min(loads.count, columns) - index) * width
                    NSBezierPath(rect: CGRect(x: x, y: rect.maxY - height, width: width, height: height)).fill()
                }
            }
        }
    }

    /// A template image in one colour, resolved for the appearance that is drawing.
    private static func tint(_ image: NSImage, _ color: NSColor, in rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        color.set()
        rect.fill(using: .sourceIn)
        context.endTransparencyLayer()
    }
}

/// System symbols at the menu bar's sizes, each made once.
private enum BarSymbols {
    private static var made: [String: NSImage?] = [:]
    static func image(_ name: String, points: CGFloat) -> NSImage? {
        let key = "\(name) \(points)"
        if let image = made[key] { return image }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: points, weight: .medium, scale: .medium))
        made[key] = image
        return image
    }
}

/// SF Symbols has no graphics-card glyph (`cpu` and `memorychip` exist, `gpu` doesn't), so this draws one: a card with a fan and a mounting bracket, as a template image that takes the colour of the text around it.
private enum GPUGlyph {
    private static var made: [CGFloat: NSImage] = [:]
    static func image(side: CGFloat) -> NSImage {
        if let image = made[side] { return image }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            let u = min(rect.width, rect.height) / 16
            func stroke(_ path: NSBezierPath, width: CGFloat = 1.15, dash: [CGFloat] = []) {
                (path.lineWidth, path.lineCapStyle, path.lineJoinStyle) = (width * u, .round, .round)
                if !dash.isEmpty { path.setLineDash(dash.map { $0 * u }, count: dash.count, phase: 0) }
                path.stroke()
            }
            func line(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat) -> NSBezierPath {
                let path = NSBezierPath()
                path.move(to: NSPoint(x: x * u, y: y * u)); path.line(to: NSPoint(x: endX * u, y: endY * u))
                return path
            }
            NSColor.black.set()
            stroke(NSBezierPath(roundedRect: NSRect(x: 1 * u, y: 3.5 * u, width: 14 * u, height: 8 * u), xRadius: 1.5 * u, yRadius: 1.5 * u))
            stroke(NSBezierPath(ovalIn: NSRect(x: 6.2 * u, y: 5.2 * u, width: 4.6 * u, height: 4.6 * u)))
            NSBezierPath(ovalIn: NSRect(x: 7.7 * u, y: 6.7 * u, width: 1.6 * u, height: 1.6 * u)).fill()
            stroke(line(3, 11.5, 3, 14))
            stroke(line(5, 13.5, 13, 13.5), width: 1.1, dash: [1.2, 1.4])
            return true
        }
        (image.isTemplate, made[side]) = (true, image)
        return image
    }
}

/// The one panel: the update row, every widget's section and the footer. It scrolls when it would not fit on the lowest display.
struct PanelFrame<Content: View>: View {
    let updates: UpdateControls?
    var notice: String? = nil
    let checkForUpdates, openSettings, quit: () -> Void
    var maxHeight = min((NSScreen.screens.map(\.visibleFrame.height).min() ?? 800) - 80, 640)
    var selection: PanelSelection? = nil
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            if let updates { UpdateRow(reminder: updates.reminder, show: checkForUpdates).padding(.vertical, 6) }
            if let notice { Text(notice).font(.system(size: 11)).padding(.horizontal, 12).padding(.vertical, 6).frame(width: Grid.width, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
            ScrollViewReader { proxy in
                // The first section's divider is moved out of sight.
                ScrollView { VStack(spacing: 0, content: content).padding(.top, -1) }.scrollBounceBehavior(.basedOnSize)
                    .onChange(of: selection?.link) { _, link in if let link { proxy.scrollTo(link) } }
            }
            Divider()
            HStack {
                Button("Settings…", action: openSettings)
                Spacer()
                if updates != nil { Button("Check for Updates…", action: checkForUpdates) }
                Spacer()
                Button("Quit", action: quit)
            }.buttonStyle(.link).padding(.horizontal, Grid.margin).padding(.vertical, 6)
        }.frame(width: Grid.width).frame(maxHeight: maxHeight).monospacedDigit().environment(selection)
            // The popover's own material lets a bright or dark window behind wash the text out.
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.92))
    }
}

/// One widget in the panel: its heading, which folds it, its history and its rows.
struct PanelSection: View {
    @Environment(PanelSelection.self) private var selection: PanelSelection?
    let title: String
    let icon: String?
    let rows: [Row]
    var graph: [Sample] = []
    var id = ""
    var severity = Severity.normal
    var body: some View {
        let folded = selection?.folded.contains(id) == true
        let attention = folded ? PanelLayout.attention(rows, severity: severity) : nil
        VStack(spacing: 0) {
            Divider().padding(.horizontal, Grid.margin)
            Button { selection?.toggle(id) } label: {
                HStack(spacing: 6) {
                    WidgetIcon(name: icon, side: 15).frame(width: 18)
                    Text(title)
                    Spacer()
                    if let attention {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                            .foregroundStyle(attention == "critical" ? Color.red : attention == "needs you" ? Color(nsColor: .needsYou) : .orange).accessibilityHidden(true)
                    }
                    Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 10)).foregroundStyle(.secondary).accessibilityHidden(true)
                }.font(.headline).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue((folded ? "collapsed" : "expanded") + (attention.map { ", " + $0 } ?? ""))
            .padding([.horizontal, .top], Grid.margin).padding(.bottom, folded ? Grid.margin : 0)
            if !folded {
                if graph.count > 1 { HistoryGraph(title: title, samples: graph) }
                PanelRows(rows: rows)
            }
        }
    }
}

struct PanelRows: View {
    @Environment(\.openURL) private var openURL
    @Environment(PanelSelection.self) private var selection: PanelSelection?
    let rows: [Row]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(PanelLayout.identified(PanelLayout.parts(Array(rows.prefix(64))), key: PanelLayout.key), id: \.id) { _, part in
                switch part {
                case .row(let row): one(row)
                case .columns(let rows): LoadColumns(rows: rows)
                case .heading(let text):
                    Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 4)
                        .accessibilityAddTraits(.isHeader)
                case .stopped(let rows):
                    let open = selection?.showsStopped == true
                    Button { selection?.showsStopped.toggle() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 12).accessibilityHidden(true)
                            Text("\(rows.count) stopped")
                        }.foregroundStyle(.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(open ? "expanded" : "collapsed")
                    if open { ForEach(PanelLayout.identified(rows) { $0.link ?? $0.label }, id: \.id) { _, row in one(row).opacity(0.75) } }
                }
            }
        }
        .font(.system(size: 11)).padding(Grid.margin)
        .frame(width: Grid.width, alignment: .leading)
    }

    @ViewBuilder private func one(_ row: Row) -> some View {
        if let url = row.link.flatMap(URL.init(string:)), url.scheme == "mtats" {
            LinkedRow(row: row) { openURL(url) }
        } else if row.label.isEmpty {
            Text(row.value).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } else {
            RowLine(row: row).textSelection(.enabled)
        }
    }
}

/// One thin column for each numbered bar, with the value of the one under the pointer.
private struct LoadColumns: View {
    let rows: [Row]
    @State private var hovered: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(rows[0].label) to \(rows.count)")
                Spacer()
                if let hovered, rows.indices.contains(hovered) { Text("\(rows[hovered].label): \(rows[hovered].value.trimmingCharacters(in: .whitespaces))") }
            }.foregroundStyle(.secondary).accessibilityHidden(true)
            HStack(spacing: 2) {
                ForEach(rows.indices, id: \.self) { index in
                    let held = min(max(rows[index].fraction ?? 0, 0), 1)
                    let severity = Severity(fraction: held)
                    GeometryReader { space in
                        Rectangle().fill(severity == .normal ? Color.accentColor : severity.color)
                            .frame(height: max(space.size.height * held, 1)).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .background(Color.primary.opacity(0.08))
                    .contentShape(Rectangle())
                    .onHover { hovered = $0 ? index : hovered == index ? nil : hovered }
                    .help("\(rows[index].label): \(rows[index].value)")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(rows[index].label)
                    .accessibilityValue(rows[index].value.trimmingCharacters(in: .whitespaces))
                }
            }.frame(height: 28)
        }
    }
}

/// A label and its value. A long name is cut in the middle and a long value at its end, with both in full in the tooltip.
private struct RowLine: View {
    let row: Row
    var body: some View {
        HStack(spacing: 8) {
            if let held = row.fraction.map({ min(max($0, 0), 1) }), row.label.count > 12 || row.value.count > 6 {
                VStack(spacing: 0) {
                    HStack { Text(row.label).lineLimit(1).truncationMode(.middle); Spacer(); Text(row.value) }
                    ProgressView(value: held).controlSize(.small).frame(height: 10).tint(tint(row.value, held)).accessibilityLabel(row.label)
                        .overlay {
                            if let mark = PanelLayout.mark(row.value) {
                                GeometryReader { space in
                                    Rectangle().frame(width: 1.5, height: 10).position(x: space.size.width * mark, y: space.size.height / 2)
                                }.accessibilityHidden(true)
                            }
                        }
                }
            } else if let held = row.fraction.map({ min(max($0, 0), 1) }) {
                Text(row.label).lineLimit(1).truncationMode(.middle).frame(width: Grid.label, alignment: .leading)
                ProgressView(value: held).controlSize(.small).frame(height: 14).tint(Severity(fraction: held).color)
                    .accessibilityLabel(row.label)
                Text(row.value).lineLimit(1).frame(minWidth: Grid.value, alignment: .trailing)
            } else {
                Text(row.label).lineLimit(1).truncationMode(.middle).frame(minWidth: Grid.name, alignment: .leading)
                Spacer(minLength: 0)
                // A value in words, such as the memory pressure, may take a second line.
                Text(row.value).lineLimit(2).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true).layoutPriority(1).contentTransition(.numericText()).animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .default, value: row.label == "Token score" ? row.value : "")
            }
        }
        .help("\(row.label): \(row.value)")
    }
    /// The week's bar by its pace, with the thresholds of mods/mtats/hooks/band.tsx; other bars by how full they are.
    private func tint(_ value: String, _ held: Double) -> Color {
        guard let mark = PanelLayout.mark(value), let used = Double(value.prefix(while: \.isNumber)) else { return Severity(fraction: held).color }
        let ahead = used - (mark * 100).rounded()
        return ahead >= 20 ? .red : ahead > 5 || used >= 100 ? Color(nsColor: .needsYou) : ahead < -5 ? .blue : .gray
    }
}

/// The state an agent's row begins with, as a mark whose shape says it without its colour.
private struct StateMark: View {
    let value: String
    var body: some View {
        let (name, color): (String, Color) = value.hasPrefix("needs you") ? ("exclamationmark.triangle.fill", Color(nsColor: .needsYou))
            : value.hasPrefix("working") ? ("circle.fill", .green) : value.hasPrefix("idle") ? ("pause.circle", .secondary)
            : value.hasPrefix("stopped") ? ("stop.fill", .secondary) : value.hasPrefix("Safe") ? ("checkmark.circle", .green) : ("circle", .secondary)
        Image(systemName: name).font(.system(size: 9)).foregroundStyle(color).frame(width: 12).accessibilityHidden(true).symbolEffect(.pulse, isActive: UserDefaults.standard.bool(forKey: "hypeMode"))
    }
}

/// A row that opens something: a button, so that the keyboard and VoiceOver reach it. The name stands over the value, and one that needs the person has two lines for it.
private struct LinkedRow: View {
    @Environment(PanelSelection.self) private var selection: PanelSelection?
    let row: Row
    let act: () -> Void
    @State private var hovering = false
    var body: some View {
        let chosen = row.link != nil && selection?.link == row.link
        Button(action: act) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                StateMark(value: row.value)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(row.value).font(.system(size: 10)).foregroundStyle(row.value.hasPrefix("needs you") ? Color.primary : Color.secondary)
                        .lineLimit(row.value.hasPrefix("needs you") || PanelLayout.isStopped(row) ? 2 : 1).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).padding(.vertical, 2).contentShape(Rectangle())
            .background(chosen ? Color.accentColor.opacity(0.3) : row.value.hasPrefix("needs you") ? Color(nsColor: .needsYou).opacity(hovering ? 0.25 : 0.15) : Color.primary.opacity(hovering ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -4).padding(.vertical, -2)
        .onHover { hovering = $0 }
        .help("\(row.label): \(row.value)")
        .id(row.link)
        .onChange(of: selection?.presses) { if chosen { act() } }
        .accessibilityLabel("Open \(row.label), \(row.value)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
