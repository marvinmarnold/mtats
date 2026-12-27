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
