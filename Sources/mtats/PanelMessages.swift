// SPDX-License-Identifier: MIT
// What the app and its panel helper say to each other, one JSON value a line on two anonymous pipes (ADR-0014).
import AppKit
import MTatsPluginKit

struct PanelWidget: Codable, Equatable { let id, name: String; let icon: String? }
/// A widget's last reading and the history's points: all of them in `show`, the new one alone in `reading`.
struct PanelState: Codable, Equatable { let id: String; let reading: Reading?; let points: [Sample] }
struct PanelShow: Codable, Equatable { let opening: Int; let item: CGRect; let widgets: [PanelState]; let folded: Set<String> }

enum ToHelper: Codable, Equatable {
    case hello(domain: String, widgets: [PanelWidget]), show(PanelShow), reading(PanelState)
    case facts(notice: String?, updateWaiting: Bool, hasUpdates: Bool), close
}
enum ToApp: Codable, Equatable {
    case shown(Int), closed(Int), open(url: URL, widget: String), folded(Set<String>), openSettings, checkForUpdates, quit
}

enum PanelWire {
    static func line<Message: Encodable>(_ message: Message) -> Data { ((try? JSONEncoder().encode(message)) ?? Data()) + Data("\n".utf8) }
    static func read<Message: Decodable>(_ line: Data) -> Message? { try? JSONDecoder().decode(Message.self, from: line) }

    /// Where the panel's window stands: centred under its item, inside the screen that holds the item.
    static func origin(item: CGRect, size: CGSize, screens: [CGRect]) -> CGPoint {
        var x = item.midX - size.width / 2
        if let screen = screens.first(where: { $0.minX <= item.midX && item.midX < $0.maxX && $0.minY < item.maxY && item.maxY <= $0.maxY }) {
            x = max(screen.minX + 8, min(x, screen.maxX - size.width - 8))
        }
        return CGPoint(x: x.rounded(), y: item.minY - size.height - 4)
    }
}
