// SPDX-License-Identifier: MIT
import Foundation

/// How often the host's clock calls a widget: on every tick, once in 60 s of ticks, or never.
public enum Cadence { case fast, slow, pushed }

/// What a widget is told on one call.
public struct SampleContext {
    public enum Reason { case tick, panelOpened }
    public var reason: Reason
    public var now: Date
    public var lowPower: Bool
    public var lookupAllowed: Bool
    public var panelOpen: Bool
    public init(reason: Reason, now: Date, lowPower: Bool, lookupAllowed: Bool, panelOpen: Bool = false) {
        (self.reason, self.now, self.lowPower, self.lookupAllowed, self.panelOpen) = (reason, now, lowPower, lookupAllowed, panelOpen)
    }
    /// Only an opened panel, with the lookup on, outside Low Power Mode. A tick can never fetch.
    public var mayFetch: Bool { reason == .panelOpened && lookupAllowed && !lowPower }
}

/// Crosses the Plugin<->Host seam. No associated types (ADR-0005).
///
/// The contract: `sample` is called on the main thread. A widget that gets an answer on another thread brings it
/// back to the main queue before `sample` reads it. nil means nothing new: the host keeps what it shows. A widget
/// schedules nothing, and starts a request only inside `sample` and only when `mayFetch` is true.
/// A finished reading may also be posted to the host, which an older host ignores (ADR-0012).
public protocol MTatsWidget: AnyObject {
    var id: String { get }
    var displayName: String { get }
    /// A system symbol's name, or one of the host's own glyphs, whose names begin with `mtats.`.
    var icon: String? { get }
    var cadence: Cadence { get }
    func sample(_ context: SampleContext) -> Reading?
}

public extension MTatsWidget {
    var cadence: Cadence { .fast }
}

/// A Plugin's entry point. The concrete implementing class MUST subclass NSObject and be
/// named via `@objc(ExactName)` matching the plugin bundle's Info.plist NSPrincipalClass key —
/// that's how Bundle.principalClass finds it at runtime (ADR-0001, ADR-0005).
public protocol PluginEntry: AnyObject {
    static func makeWidgets() -> [MTatsWidget]
}

/// Every Plugin bundle must declare this exact integer in its Info.plist under
/// MTatsPluginAPIVersion. The Host rejects any mismatch (ADR-0004).
public let pluginAPIVersion: Int = 3
