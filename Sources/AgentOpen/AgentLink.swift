// SPDX-License-Identifier: MIT
// `mtats://agent/<id>`, the one way to open an agent. No class lives in this target: the app and the agents
// plugin each hold their own copy of it, and two copies of a class would clash.
import Foundation

public enum AgentLink {
    public static func isID(_ id: String) -> Bool {
        (8...36).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || $0 == 45 }
            && id.utf8.first != 45 // it must never read as a flag
    }

    public static func url(_ id: String) -> String? { isID(id) ? "mtats://agent/" + id : nil }

    /// The id of a link that has exactly that shape, or nil. A web page can send any URL at all.
    public static func id(_ url: URL) -> String? {
        let text = url.absoluteString, head = "mtats://agent/"
        guard text.hasPrefix(head) else { return nil }
        let id = String(text.dropFirst(head.count))
        return isID(id) ? id : nil
    }

    /// The id of an agent of another tool is its process, "<pid>-<start>", the start in microseconds since 1970.
    public static func process(_ id: String) -> (pid: Int32, start: Int64)? {
        let parts = id.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let pid = Int32(parts[0]), pid > 1, let start = Int64(parts[1]) else { return nil }
        return (pid, start)
    }

    /// The text as a terminal hyperlink (OSC 8). It takes no columns.
    public static func wrap(_ text: String, link: String) -> String { "\u{1B}]8;;\(link)\u{1B}\\\(text)\u{1B}]8;;\u{1B}\\" }
}
