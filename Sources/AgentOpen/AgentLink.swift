// SPDX-License-Identifier: MIT
// `mtats://agent/<id>`, the one way to open an agent. No class lives in this target: the app and the agents
// plugin each hold their own copy of it, and two copies of a class would clash.
import CryptoKit
import Foundation

public enum AgentLink {
    public static func isID(_ id: String) -> Bool {
        (8...36).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || $0 == 45 }
            && id.utf8.first != 45 // it must never read as a flag
    }

    /// The link to an agent, signed when there is a key (`LinkKey`).
    public static func url(_ id: String, key: Data? = nil) -> String? {
        isID(id) ? "mtats://agent/" + id + (key.map { "?k=" + signature(id, key: $0) } ?? "") : nil
    }

    /// The id and the signature of a link that has exactly that shape, or nil. A web page can send any URL at all.
    public static func parse(_ url: URL) -> (id: String, signature: String?)? {
        let text = url.absoluteString, head = "mtats://agent/"
        guard text.hasPrefix(head) else { return nil }
        let rest = text.dropFirst(head.count), end = rest.firstIndex(of: "?") ?? rest.endIndex
        let id = String(rest[..<end]), query = rest[end...]
        guard isID(id) else { return nil }
        if query.isEmpty { return (id, nil) }
        let signature = query.dropFirst(3)
        guard query.hasPrefix("?k="), signature.utf8.count == 32,
              signature.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return (id, String(signature))
    }

    /// The first 32 hex digits of HMAC-SHA256(key, id).
    static func signature(_ id: String, key: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(id.utf8), using: SymmetricKey(data: key)).prefix(16)
            .map { String(format: "%02x", $0) }.joined()
    }

    /// Compared in constant time.
    public static func isSigned(_ id: String, _ signature: String?, key: Data?) -> Bool {
        guard let signature, let key else { return false }
        let right = Array(self.signature(id, key: key).utf8), given = Array(signature.utf8)
        guard right.count == given.count else { return false }
        return zip(right, given).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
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
