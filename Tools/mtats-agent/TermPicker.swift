// SPDX-License-Identifier: MIT
// The list in a popup of mtats term: type to filter, arrows to move, Enter to take, Esc to leave.
import AgentsCore
import Foundation

/// The row taken, or with `typed` what was typed when no row matches it. Nil when left.
func pick(head: [String], rows: [String], typed: Bool = false) -> (index: Int?, text: String)? {
    var old = termios()
    tcgetattr(0, &old)
    var raw = old
    cfmakeraw(&raw)
    tcsetattr(0, TCSANOW, &raw)
    defer { tcsetattr(0, TCSANOW, &old) }
    var filter: [UInt8] = [], at = 0
    while true {
        var size = winsize()
        _ = ioctl(1, UInt(TIOCGWINSZ), &size)
        let width = max(20, Int(size.ws_col)), room = max(1, Int(size.ws_row) - head.count - 2)
        let text = String(decoding: filter, as: UTF8.self)
        let words = text.lowercased().split(separator: " ")
        let shown = rows.indices.filter { i in words.allSatisfy { rows[i].lowercased().contains($0) } }
        at = max(0, min(at, shown.count - 1))
        var out = "\u{1B}[2J\u{1B}[H" + head.map { "\u{1B}[2m\(Bar.cut($0, width))\u{1B}[0m\r\n" }.joined()
        for i in max(0, at - room + 1)..<min(shown.count, max(room, at + 1)) {
            out += (i == at ? "\u{1B}[7m" : "") + Bar.cut(Bar.clean(rows[shown[i]]), width) + "\u{1B}[0m\r\n"
        }
        out += "> " + Bar.clean(text)
        FileHandle.standardOutput.write(Data(out.utf8))
        var bytes = [UInt8](repeating: 0, count: 64)
        let n = read(0, &bytes, bytes.count)
        if n <= 0 { return nil }
        switch Array(bytes[0..<n]) {
        case [27], [3]: return nil
        case [13], [10]:
            if !shown.isEmpty { return (shown[at], text) }
            if typed, !text.isEmpty { return (nil, text) }
        case [27, 91, 65], [16]: at -= 1
        case [27, 91, 66], [14]: at += 1
        case [127], [8]: if !filter.isEmpty { filter.removeLast() }
        case let key where key[0] >= 32: filter += key; at = 0
        default: break
        }
    }
}
