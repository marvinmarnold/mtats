// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import mtats

final class PanelMessagesTests: XCTestCase {
    private func same<Message: Codable & Equatable>(_ message: Message, line: UInt = #line) {
        let sent = PanelWire.line(message)
        XCTAssertEqual(sent.filter { $0 == 10 }.count, 1, "one line", line: line)
        XCTAssertEqual(PanelWire.read(sent.dropLast()), message, line: line)
    }

    func test_eachMessage_arrivesAsItWasSent() {
        let reading = Reading(lines: [Line("1\n2", icon: "cpu")], severity: .warning, rows: [Row("a", "b\nc", fraction: 0.5, link: "mtats://agent/x")], load: 0.25)
        let state = PanelState(id: "cpu", reading: reading, points: [Sample(time: Date(timeIntervalSinceReferenceDate: 1.5), value: 0.5)])
        same(ToHelper.hello(domain: "com.mtats.app", widgets: [PanelWidget(id: "cpu", name: "CPU", icon: nil)]))
        same(ToHelper.show(PanelShow(opening: 3, item: CGRect(x: 1, y: 2, width: 3, height: 4), widgets: [state], folded: ["ram"])))
        same(ToHelper.reading(state))
        same(ToHelper.facts(notice: "x", updateWaiting: true, hasUpdates: true))
        same(ToHelper.close)
        for message: ToApp in [.shown(1), .closed(1), .open(url: URL(string: "mtats://agent/x")!, widget: "agents"), .folded(["cpu"]), .openSettings, .checkForUpdates, .quit] { same(message) }
    }

    func test_thePanel_standsUnderItsItemAndOnItsScreen() {
        let screens = [CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: 0, width: 800, height: 900)]
        let size = CGSize(width: 280, height: 300)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { PanelWire.origin(item: CGRect(x: x, y: y, width: 40, height: 24), size: size, screens: screens) }
        XCTAssertEqual(at(500, 776), CGPoint(x: 380, y: 472))
        XCTAssertEqual(at(960, 776).x, 712, "kept on the first screen")
        XCTAssertEqual(at(1000, 876).x, 1008, "and on the second")
    }
}
