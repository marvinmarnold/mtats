// SPDX-License-Identifier: MIT

/// What a widget hands over, as plain values: the host draws it. It is also the file format of widgets written
/// as files, so a change to a public type here is a new plugin API version (ADR-0006).
public struct Reading: Equatable, Codable {
    public var lines: [Line]
    public var severity: Severity
    public var rows: [Row]
    /// The raw load from 0 to 1. Nothing on screen is compared with it or observes it.
    public var load: Double?
    public init(lines: [Line], severity: Severity = .normal, rows: [Row] = [], load: Double? = nil) {
        (self.lines, self.severity, self.rows, self.load) = (lines, severity, rows, load)
    }
}

/// One line of the menu bar. A text keeps the spaces its format gives it.
public struct Line: Equatable, Codable {
    public var text: String
    public var icon: String?
    public init(_ text: String, icon: String? = nil) { (self.text, self.icon) = (text, icon) }
}

/// One row of a dropdown; a fraction from 0 to 1 draws a bar. With an empty label the value is a note.
public struct Row: Equatable, Codable {
    public var label: String
    public var value: String
    public var fraction: Double?
    /// A URL that a press on the row opens. The host follows the `mtats` scheme only (ADR-0009).
    public var link: String?
    public init(_ label: String, _ value: String, fraction: Double? = nil, link: String? = nil) {
        (self.label, self.value, self.fraction, self.link) = (label, value, fraction, link)
    }
}

public enum Severity: String, Codable {
    case normal, warning, critical

    /// The one rule for a load: quiet until something is genuinely busy.
    public init(fraction: Double) { self = fraction >= 0.9 ? .critical : fraction >= 0.75 ? .warning : .normal }
}
