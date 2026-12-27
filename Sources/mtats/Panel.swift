// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// What a press on an item does, apart from AppKit so that a test can hold it. Every item acts at the press, so a
/// panel that the same press has just closed (its own transient behaviour or the click-away monitor can come
/// before the action) closed milliseconds ago, however long the button is held.
enum PanelPress: Equatable {
    case open, close, nothing
    static let samePress: TimeInterval = 0.25
    static func answer(isOpen: Bool, closedAt: TimeInterval?, now: TimeInterval) -> PanelPress {
        if isOpen { return .close }
        return closedAt.map { now - $0 < samePress } ?? false ? .nothing : .open
    }
}
