// SPDX-License-Identifier: MIT
import AppKit
import Observation
import SwiftUI

/// Which items there are and what each holds, apart from AppKit for a test. macOS silently hides a status item that doesn't fit right of a notch, and an app can't claim more room: the only remedy is to take less.
enum BarLayout {
    /// What the person chose; with no choice ("Automatic"), one item for all when a display with a notch, which only a built-in one has, is the only display. Nothing asks whether an item is on screen.
    static func isCompact(asked: Bool?, notches: [Bool]) -> Bool { asked ?? (notches == [true]) }

    /// Each item's `autosaveName` and its widgets. macOS keys an item's saved place and visibility on the name; its own "Item-N" follows the order of creation and strands items after a relaunch or a display change.
    static func groups(_ ids: [String], compact: Bool) -> [(name: String, ids: [String])] {
        let ids = ids == ["checkup"] ? ids : ids.filter { $0 != "checkup" } // it has an item only when nothing else has one
        return compact ? (ids.isEmpty ? [] : [("mtats.compact", ids)]) : ids.map { ("mtats.widget.\($0)", [$0]) }
    }

    /// What the panel shows for a press on `ids`: those alone, and Checkup, which has no item, below CPU or else below the first widget.
    static func opened(_ ids: [String], shown: [String]) -> [String] {
        let host = shown.contains("cpu") ? "cpu" : shown.first { $0 != "checkup" }
        return shown.contains("checkup") && host.map(ids.contains) == true ? ids + ["checkup"] : ids
    }

    /// Whose label lies under `x`, given where each begins: a gap is halved, a margin belongs to its neighbour.
    static func index(at x: CGFloat, lefts: [CGFloat]) -> Int { lefts.lastIndex { x >= $0 - 1.5 } ?? 0 }
}

/// One status item and the labels of its widgets, drawn by one view. The view takes no clicks: they are the NSStatusBarButton's, which holds it.
final class BarItem: NSView {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let widgets: [WidgetState]
    private var contents: [LabelContent] = []
    private var labels: [WidgetLabel] = []
    /// As wide as each label has ever been, so a value changing digit count doesn't shift what stands beside it.
    private var widest: [CGFloat]
    private let spoken: [NSAccessibilityElement]

    init(name: String, widgets: [WidgetState], panel: Panel) {
        self.widgets = widgets
        widest = widgets.map { _ in 0 }
        spoken = widgets.map { _ in NSAccessibilityElement() }
        super.init(frame: .zero)
        for (state, element) in zip(widgets, spoken) {
            element.setAccessibilityRole(.unknown)
            element.setAccessibilityLabel(state.widget.displayName)
            element.setAccessibilityParent(self)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityChildren(spoken)
        item.autosaveName = name
        item.isVisible = true // 0.2 hid items, and macOS kept that under the name
        item.button?.target = panel
        item.button?.action = #selector(Panel.press(_:))
        // At the press on macOS 26 too, as macOS 27 does by itself: `PanelPress` counts on it.
        item.button?.sendAction(on: .leftMouseDown)
        item.button?.addSubview(self)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    /// A light, dark or tinted bar: the same label in other colours.
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    /// In the one item for all, the widget under the mouse press. None for a press by key or VoiceOver.
    var pressed: String? {
        guard widgets.count > 1, let event = NSApp.currentEvent, event.type == .leftMouseDown, event.window === window else { return nil }
        return widgets[BarLayout.index(at: convert(event.locationInWindow, from: nil).x, lefts: widgets.indices.map(left))].widget.id
    }

    var jump: URL? { // for a mouse press on the mark of who waits: the first agent, which heads the list
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown, event.window === window, let i = widgets.firstIndex(where: { $0.widget.isOwnAgents }), let end = labels[i].markEnd else { return nil }
        let x = convert(event.locationInWindow, from: nil).x - left(i) - (widest[i] - labels[i].size.width) / 2
        return x <= end + 2 && (i == 0 || x >= -1.5) ? widgets[i].held?.reading.rows.compactMap(\.link).first.flatMap { URL(string: $0) } : nil
    }

    /// Reads the labels, and asks to be told of the next change of any of them.
    private func refresh() {
        let latest = withObservationTracking { widgets.map(\.label) } onChange: { [weak self] in
            DispatchQueue.main.async { self?.refresh() }
        }
        guard latest != contents else { return }
        contents = latest
        labels = zip(widgets, latest).map { state, label in
            WidgetLabel(icon: state.widget.icon, lines: label.lines, severity: label.severity, spoken: label.spoken, look: label.look, loads: label.loads, runsOut: label.runsOut)
        }
        item.button?.toolTip = labels.compactMap(\.waiting).first // who waits, in words
        widest = zip(widest, labels).map { max($0, $1.size.width.rounded(.up)) }
        fit()
        for (index, element) in spoken.enumerated() {
            element.setAccessibilityValue(labels[index].spokenValue)
            element.setAccessibilityFrameInParentSpace(NSRect(x: left(index), y: 0, width: widest[index], height: bounds.height))
        }
        needsDisplay = true
    }

    /// Where a widget's place begins: no margin of our own, 3 between neighbours.
    private func left(_ index: Int) -> CGFloat { widest.prefix(index).reduce(0) { $0 + $1 + 3 } }

    /// Written only when it differs, so that a label that keeps its width costs the window server nothing more.
    private func fit() {
        let size = NSSize(width: max(0, left(widest.count) - 3), height: NSStatusBar.system.thickness)
        if frame.size != size { frame = NSRect(origin: .zero, size: size) }
        if item.length != size.width { item.length = size.width }
    }

    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? 2
        for (index, label) in labels.enumerated() {
            label.draw(at: CGPoint(x: left(index) + (widest[index] - label.size.width) / 2, y: (bounds.height - label.size.height) / 2), scale: scale)
        }
    }
}

/// Draws again when something that `content` reads from the store has changed.
struct Observed<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}
