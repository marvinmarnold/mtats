// SPDX-License-Identifier: MIT
// Temporary, deleted by item 5 of docs/plans/phase-2.md: widgets with a timer and views of their own.
import SwiftUI

public protocol LegacyWidget: MTatsWidget {
    /// Safe to call again with another interval without stop(); stop() is safe without start().
    func start(interval: TimeInterval)
    func stop()
    func menuBarView() -> AnyView
    func detailView() -> AnyView
}

public extension LegacyWidget {
    var icon: String? { nil }
    var cadence: Cadence { .pushed }
    func sample(_ context: SampleContext) -> Reading? { nil }
}

/// Only Network has a public IP to look up.
public protocol PublicIPToggleable: AnyObject {
    func setPublicIPLookupEnabled(_ enabled: Bool)
}
