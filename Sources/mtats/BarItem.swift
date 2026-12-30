// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// Which items there are and what each holds, apart from AppKit so that a test can hold it. On a notched display
/// macOS silently hides any status item that doesn't fit to the right of the notch, and an app can't claim more
/// room; the only remedy is to take less.
enum BarLayout {
    /// What the person chose; with no choice ("Automatic"), one item for all when a display with a notch, which only
    /// a built-in one has, is the only display. Nothing asks whether an item is on screen.
    static func isCompact(asked: Bool?, notches: [Bool]) -> Bool { asked ?? (notches == [true]) }

    /// Each item's `autosaveName` and its widgets. macOS keys a status item's saved position and visibility on the
    /// name; without one it falls back to an anonymous "Item-N" that changes whenever items are created in a
    /// different order, which strands items in the wrong place (or nowhere) after relaunches and display changes.
    static func groups(_ ids: [String], compact: Bool) -> [(name: String, ids: [String])] {
        if compact { return ids.isEmpty ? [] : [("mtats.compact", ids)] }
        return ids.map { ("mtats.widget.\($0)", [$0]) }
    }
}

/// One status item and the labels of its widgets.
/// NSView's default hit-testing claims any click inside its bounds, including a plain
/// non-interactive SwiftUI Text, which would swallow clicks meant for the NSStatusBarButton
/// hosting it. Returning nil lets the click pass through.
final class BarItem: NSHostingView<AnyView> {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    init(name: String, widgets: [WidgetState], panel: Panel) {
        super.init(rootView: AnyView(HStack(spacing: 3) {
            ForEach(widgets, id: \.widget.id) { state in
                GrowOnly { Observed { WidgetLabel(icon: state.widget.icon, lines: state.label.lines, severity: state.label.severity, name: state.widget.displayName,
                                               look: state.label.look, loads: state.label.loads, asks: state.label.asks, runsOut: state.label.runsOut) } }
            }
        }))
        item.autosaveName = name
        item.isVisible = true // 0.2 hid items, and macOS kept that under the name
        item.button?.target = panel
        item.button?.action = #selector(Panel.press(_:))
        // At the press on macOS 26 too, as macOS 27 does by itself: `PanelPress` counts on it.
        item.button?.sendAction(on: .leftMouseDown)
        item.button?.addSubview(self)
        fit()
    }
    required init(rootView: AnyView) { fatalError() }
    required init?(coder: NSCoder) { fatalError() }

    /// Written only when it differs, so that a label that keeps its width costs the window server nothing more.
    private func fit() {
        let size = NSSize(width: fittingSize.width.rounded(.up), height: NSStatusBar.system.thickness)
        if frame.size != size { frame = NSRect(origin: .zero, size: size) }
        if item.length != size.width { item.length = size.width }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Each layout pass, so the item can grow when the content gets wider. (Overriding
    /// invalidateIntrinsicContentSize doesn't work for this: NSHostingView doesn't route
    /// content-size changes through it, verified with a status-item probe.)
    private var isFitting = false
    override func layout() {
        super.layout()
        // Resizing here triggers another layout pass; don't recurse.
        guard !isFitting else { return }
        isFitting = true
        fit()
        isFitting = false
    }
}

/// As wide as its content has ever been, so a value changing digit count doesn't shift what stands beside it.
struct GrowOnly: Layout {
    func makeCache(subviews: Subviews) -> CGFloat { 0 }
    func updateCache(_ widest: inout CGFloat, subviews: Subviews) {}
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache widest: inout CGFloat) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        widest = max(widest, size.width.rounded(.up))
        return CGSize(width: widest, height: size.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout CGFloat) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
    }
}

/// Draws again when something that `content` reads from the store has changed.
struct Observed<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}
