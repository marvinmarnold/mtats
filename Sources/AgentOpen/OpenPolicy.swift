// SPDX-License-Identifier: MIT
// What a link may do: who sent it, whether the agent lives, when to ask and how often.
import Foundation

public enum LinkSource: Sendable { case inApp, signed, unsigned }

public enum OpenDecision: Equatable, Sendable { case focus, open, askToOpen, askToStart }

public enum OpenPolicy {
    /// A listed pid is no proof of life. `born` holds the birth times of this user's processes, read from the
    /// process table: a pid that is not in it, or has no birth time, is not this agent running.
    public static func livePID(_ pid: Int32?, born: [Int32: Int64]) -> Int32? { pid.flatMap { born[$0, default: 0] > 0 ? $0 : nil } }

    /// A tab that is there is only focused. A new one is opened without asking for a press in the app, and for a
    /// live session also for a link this Mac signed. Starting a stopped job from a link always asks.
    public static func decide(_ source: LinkSource, stopped: Bool, tabPresent: Bool) -> OpenDecision {
        if tabPresent { return .focus }
        if source == .inApp { return .open }
        if stopped { return .askToStart }
        return source == .signed ? .open : .askToOpen
    }

    /// The program that runs the agent, when it is Claude Code itself (not `node`), else the one looked up.
    public static func binary(running: String?, found: String?) -> String? {
        guard let running, (running as NSString).lastPathComponent == "claude" || running.contains("/claude/versions/") else { return found }
        return running
    }

    /// A name or a folder for a prompt: no control or direction characters, and not too long.
    public static func shown(_ text: String, limit: Int) -> String {
        let kept = text.unicodeScalars.filter {
            ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
        }
        let clean = String(String.UnicodeScalarView(kept))
        return clean.count > limit ? String(clean.prefix(limit - 1)) + "…" : clean
    }
}

/// A web page can send links as fast as it likes.
public struct OpenGate: Sendable {
    static let apart: TimeInterval = 3, attaching: TimeInterval = 30
    private var last: TimeInterval?
    private var attached: [String: TimeInterval] = [:]
    public init() {}

    /// Times are seconds of a clock that never goes back. A press in the app is never dropped.
    public mutating func accept(at now: TimeInterval, inApp: Bool) -> Bool {
        if !inApp, let last, now - last < Self.apart { return false }
        last = now
        return true
    }

    /// The end of a prompt counts as handled too.
    public mutating func finished(at now: TimeInterval) { last = now }

    /// `claude attach` takes a moment to show in the process table: until then the tab is remembered.
    public mutating func opened(_ id: String, at now: TimeInterval) { attached[id] = now }
    public func justOpened(_ id: String, at now: TimeInterval) -> Bool { attached[id].map { now - $0 < Self.attaching } ?? false }
}
