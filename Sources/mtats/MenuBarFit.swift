// Sources/mtats/MenuBarFit.swift
// SPDX-License-Identifier: MIT
import CoreGraphics

/// Pure decisions about fitting our indicators into the menu bar. On a notched display macOS
/// silently hides any status item that doesn't fit to the right of the notch, and an app can't
/// claim more room; the only remedy is to take less (see StatusBarController's combined mode).
public enum MenuBarFit {
    public static let edgePadding: CGFloat = 2
    public static let slotGap: CGFloat = 3
    /// What a widget's own item holds beside its content, half on each side.
    public static let itemPadding: CGFloat = 4

    /// `itemFrame` is the status item's window frame in screen coordinates (nil when it has no window).
    public static func isHidden(itemFrame: CGRect?, hasScreen: Bool, usable: CGRect) -> Bool {
        guard let itemFrame, hasScreen else { return true }
        return itemFrame.minX < usable.minX - 0.5 || itemFrame.maxX > usable.maxX + 0.5
    }

    /// Auto-collapse exists for a crowded built-in (notched) menu bar. Once an external monitor is
    /// attached it may be the main display, so nothing is collapsed on the user's behalf.
    public static func autoCollapseAllowed(displayIsBuiltIn: [Bool]) -> Bool {
        !displayIsBuiltIn.isEmpty && displayIsBuiltIn.allSatisfy { $0 }
    }

    /// Positions content widths left to right inside one status item.
    public static func layout(widths: [CGFloat]) -> (offsets: [CGFloat], total: CGFloat) {
        guard !widths.isEmpty else { return ([], 0) }
        var offsets: [CGFloat] = []
        var x = edgePadding
        for width in widths {
            offsets.append(x)
            x += width + slotGap
        }
        return (offsets, x - slotGap + edgePadding)
    }
}

/// One odd reading (display waking, a Space switch) must not permanently collapse the bar.
public struct HiddenDebounce {
    public static let threshold = 3
    private var streak = 0

    /// Returns true once `threshold` consecutive readings were hidden.
    public mutating func record(hidden: Bool) -> Bool {
        streak = hidden ? streak + 1 : 0
        return streak >= Self.threshold
    }

    public mutating func reset() { streak = 0 }
}

/// Where the Settings window opens: hanging just under the menu bar beneath the ⚙ item (like a
/// dropdown), not centered on screen, which left it far from the menu it was opened from.
public enum SettingsPlacement {
    public static let gap: CGFloat = 4

    /// Bottom-left origin in AppKit screen coordinates. `anchor` is the status item's window
    /// frame; `visible` is the screen's visibleFrame (already excludes the menu bar).
    public static func origin(size: CGSize, below anchor: CGRect, in visible: CGRect) -> CGPoint {
        let x = min(max(anchor.midX - size.width / 2, visible.minX), visible.maxX - size.width)
        return CGPoint(x: x, y: anchor.minY - gap - size.height)
    }
}
