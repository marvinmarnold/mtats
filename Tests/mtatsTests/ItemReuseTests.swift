// SPDX-License-Identifier: MIT
import XCTest
import MTatsPluginKit
@testable import mtats

private final class StubWidget: MTatsWidget {
    let id: String
    var displayName: String { id }
    let icon: String? = nil
    init(_ id: String) { self.id = id }
    func sample(_ context: SampleContext) -> Reading? { Reading(lines: [Line("12%")]) }
}

final class ItemReuseTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func test_startingInCompact_makesOneItemAtOnce() {
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        settings.compactMenuBar = true
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
        controller.present(widgets: [StubWidget("a"), StubWidget("b")])
        XCTAssertEqual(Array(controller.items.keys), ["mtats.compact"])
    }

    func test_aNewCompactItem_takesTheRightmostSavedPlace_andKeepsItsOwnLater() {
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        settings.compactMenuBar = true
        let keys = ["widget.right-a", "widget.right-b", "compact"].map { "NSStatusItem Preferred Position mtats.\($0)" }
        keys.forEach(UserDefaults.standard.removeObject)
        defer { keys.forEach(UserDefaults.standard.removeObject) }
        UserDefaults.standard.set(500.0, forKey: keys[0])
        UserDefaults.standard.set(400.0, forKey: keys[1])
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
        controller.present(widgets: [StubWidget("right-a"), StubWidget("right-b")])
        XCTAssertEqual(UserDefaults.standard.double(forKey: keys[2]), 400)
        UserDefaults.standard.set(123.0, forKey: keys[2])
        settings.compactMenuBar = false; controller.applyEnabledState()
        wait(0.5)
        settings.compactMenuBar = true; controller.applyEnabledState()
        wait(0.5)
        XCTAssertEqual(UserDefaults.standard.double(forKey: keys[2]), 123)
    }

    func test_switchingCheckupOffAndOn_keepsTheVerySameItems() {
        _ = NSApplication.shared
        for compact in [false, true] {
            let defaults = temporaryDefaults()
            let settings = SettingsStore(defaults: defaults)
            settings.compactMenuBar = compact
            let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
            controller.present(widgets: [StubWidget("same-a"), StubWidget("checkup")])
            let before = controller.items
            XCTAssertEqual(before.count, 1)
            for isOn in [false, true] {
                settings.setEnabled(isOn, widgetID: "checkup"); controller.applyEnabledState()
                XCTAssertEqual(controller.items.count, 1)
                XCTAssertTrue(controller.items.allSatisfy { before[$0.key] === $0.value }, "compact: \(compact)")
            }
        }
    }

    // 0.2 hid the compact item while the items were separate, and macOS kept that under its name.
    func test_theStoredHiddenCompactItem_isForgottenBeforeItIsMade() {
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        settings.compactMenuBar = true
        let keys = ["Visible", "VisibleCC"].map { "NSStatusItem \($0) mtats.compact" }
        defer { keys.forEach(UserDefaults.standard.removeObject) }
        keys.forEach { UserDefaults.standard.set(false, forKey: $0) }
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
        controller.present(widgets: [StubWidget("hidden-a")])
        for key in keys { XCTAssertNotEqual(UserDefaults.standard.object(forKey: key) as? Bool, false, key) }
    }

    // macOS 27 starts the app again when it quits with items on the bar, and removing an item deletes its saved place.
    func test_leavingTheMenuBar_removesEveryItem_andKeepsTheirSavedPlaces() {
        _ = NSApplication.shared
        for compact in [false, true] {
            let defaults = temporaryDefaults()
            let settings = SettingsStore(defaults: defaults)
            settings.compactMenuBar = compact
            let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
            let names = compact ? ["mtats.compact"] : ["mtats.widget.quit-a", "mtats.widget.quit-b"]
            let keys = names.map { "NSStatusItem Preferred Position \($0)" }
            defer { keys.forEach(UserDefaults.standard.removeObject) }
            controller.present(widgets: [StubWidget("quit-a"), StubWidget("quit-b")])
            for (index, key) in keys.enumerated() { UserDefaults.standard.set(400.0 + Double(index), forKey: key) }

            let left = expectation(description: "done is called")
            let start = ProcessInfo.processInfo.systemUptime
            controller.leaveMenuBar {
                XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - start, 0.25)
                left.fulfill()
            }
            XCTAssertTrue(controller.items.isEmpty)
            // macOS does this to a running app when its items go, though not to a test process.
            keys.forEach(UserDefaults.standard.removeObject)
            controller.leaveMenuBar { XCTFail("a second quit must not start over: the places are deleted by now") }
            settings.compactMenuBar = !compact; controller.applyEnabledState()
            XCTAssertTrue(controller.items.isEmpty, "no item may come back")
            wait(for: [left], timeout: 5)
            XCTAssertEqual(keys.map { UserDefaults.standard.double(forKey: $0) }, keys.indices.map { 400.0 + Double($0) })
        }
    }

    // Removing an item deletes the place a person gave it; the test plays macOS's part, as the quit test does.
    func test_aSavedPlaceDeletedDuringAChange_isBackAfter300ms() {
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        settings.compactMenuBar = false
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
        let key = "NSStatusItem Preferred Position mtats.widget.place-a"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        controller.present(widgets: [StubWidget("place-a"), StubWidget("place-b")])
        UserDefaults.standard.set(321.0, forKey: key)
        settings.setEnabled(false, widgetID: "place-a"); controller.applyEnabledState()
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(UserDefaults.standard.double(forKey: key), 321)
    }

    // A second change, or a quit, inside the 0.3 s finds the first change's place deleted already.
    func test_aPlaceDeletedByOneChange_survivesAnotherChangeAndAQuitThatFollowAtOnce() {
        _ = NSApplication.shared
        for quits in [false, true] {
            let defaults = temporaryDefaults()
            let settings = SettingsStore(defaults: defaults)
            settings.compactMenuBar = false
            let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
            let ids = ["over-a-\(quits)", "over-b-\(quits)"]
            let keys = ids.map { "NSStatusItem Preferred Position mtats.widget.\($0)" }
            defer { keys.forEach(UserDefaults.standard.removeObject) }
            controller.present(widgets: ids.map { StubWidget($0) })
            for key in keys { UserDefaults.standard.set(222.0, forKey: key) }
            settings.setEnabled(false, widgetID: ids[0]); controller.applyEnabledState()
            UserDefaults.standard.removeObject(forKey: keys[0])
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            var left = false
            if quits {
                controller.leaveMenuBar { left = true }
            } else {
                settings.setEnabled(false, widgetID: ids[1]); controller.applyEnabledState()
            }
            XCTAssertTrue(controller.items.isEmpty, "no item stands during the wait")
            UserDefaults.standard.removeObject(forKey: keys[1])
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            XCTAssertEqual(left, quits)
            XCTAssertTrue(controller.items.isEmpty, "both widgets are off, or the app has left")
            XCTAssertEqual(keys.map { UserDefaults.standard.double(forKey: $0) }, [222, 222], "quits: \(quits)")
        }
    }

    // Items that nobody dragged have no saved place, so the order of showing is all that places them.
    func test_afterAChangeToCompactAndBack_theItemsStandInListOrder() throws {
        // An installed mtats crowds the bar with its own items, and macOS then places new ones out of order.
        try XCTSkipUnless(NSRunningApplication.runningApplications(withBundleIdentifier: "com.mtats.app").isEmpty,
                          "quit the running mtats to check the item order")
        _ = NSApplication.shared
        let defaults = temporaryDefaults()
        let settings = SettingsStore(defaults: defaults)
        settings.compactMenuBar = false
        let controller = StatusBarController(settings: settings, loader: PluginLoader(defaults: defaults))
        let ids = (1...4).map { "order-\($0)" }
        controller.present(widgets: ids.map { StubWidget($0) })
        func fromTheRight() -> [String] {
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            let places = ids.map { (id: $0, x: controller.items["mtats.widget.\($0)"]?.item.button?.window?.frame.minX ?? -1) }
            return places.sorted { $0.x > $1.x }.map(\.id)
        }
        XCTAssertEqual(fromTheRight(), ids, "at the first showing")
        settings.compactMenuBar = true; controller.applyEnabledState()
        _ = fromTheRight()
        settings.compactMenuBar = false; controller.applyEnabledState()
        XCTAssertEqual(fromTheRight(), ids, "after compact and back")
        settings.compactMenuBar = true; controller.applyEnabledState()
        settings.compactMenuBar = false; controller.applyEnabledState()
        XCTAssertEqual(fromTheRight(), ids, "after two changes in one turn")
        settings.compactMenuBar = true; controller.applyEnabledState()
        wait(0.1)
        settings.compactMenuBar = false; controller.applyEnabledState()
        XCTAssertTrue(controller.items.isEmpty, "the wait starts again")
        XCTAssertEqual(fromTheRight(), ids, "after a change during the wait")
        settings.compactMenuBar = true; controller.applyEnabledState()
        let left = expectation(description: "left")
        controller.leaveMenuBar { left.fulfill() }
        wait(for: [left], timeout: 5)
        wait(0.5)
        XCTAssertTrue(controller.items.isEmpty, "a quit during the wait brings nothing back")
    }
}
