// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import mtats

final class BarLookTests: XCTestCase {
    func test_settingsFromBeforeTheChoice_keepTextAndThePluginsOrder() {
        let defaults = temporaryDefaults()
        defaults.set(false, forKey: "widget.ram.enabled")
        defaults.set(true, forKey: "combineMenuBarItems")
        let settings = SettingsStore(defaults: defaults)
        XCTAssertEqual(settings.look(widgetID: "cpu"), .text)
        XCTAssertEqual(settings.ordered(["a", "b", "c"]) { $0 }, ["a", "b", "c"])
        XCTAssertFalse(settings.isEnabled(widgetID: "ram"))
        XCTAssertEqual(settings.compactMenuBar, true)
    }

    func test_look_persists_andAnUnknownOneReadsAsText() {
        let defaults = temporaryDefaults()
        SettingsStore(defaults: defaults).setLook(.graph, widgetID: "cpu")
        XCTAssertEqual(SettingsStore(defaults: defaults).look(widgetID: "cpu"), .graph)
        defaults.set("pie", forKey: "widget.cpu.look")
        XCTAssertEqual(SettingsStore(defaults: defaults).look(widgetID: "cpu"), .text)
    }

    func test_move_swapsNeighbours_stopsAtTheEnds_andANewWidgetFollows() {
        let defaults = temporaryDefaults(), settings = SettingsStore(defaults: defaults)
        XCTAssertNil(settings.move("a", by: -1, in: ["a", "b", "c"]))
        XCTAssertNil(settings.move("c", by: 1, in: ["a", "b", "c"]))
        XCTAssertEqual(settings.move("c", by: -1, in: ["a", "b", "c"]), "b")
        XCTAssertEqual(SettingsStore(defaults: defaults).ordered(["new", "a", "b", "c"]) { $0 }, ["a", "c", "b", "new"])
    }

    func test_label_drawsTheLoadInTheChosenLook_andStaysTextWithoutOne() {
        let fixture = StoreFixture(self), loaded = CountingWidget("loaded"), plain = CountingWidget("plain")
        loaded.next = Reading(lines: [Line("50%")], load: 0.5)
        plain.next = Reading(lines: [Line("1")])
        fixture.settings.setLook(.graph, widgetID: "plain")
        let state = fixture.store.add(loaded), other = fixture.store.add(plain)
        XCTAssertEqual(state.label.look, .text)
        fixture.settings.setLook(.bar, widgetID: "loaded")
        fixture.store.settingsChanged()
        XCTAssertEqual(state.label.look, .bar)
        XCTAssertEqual(state.label.loads, [0.5])
        XCTAssertEqual(other.label.look, .text)
    }

    /// The words are the ones AgentsWidget writes (AgentsTests holds it to them).
    func test_theWeekIsMarked_onlyWhenItsRowSaysItRunsShort() {
        func label(_ value: String) -> LabelContent {
            let fixture = StoreFixture(self), agents = CountingWidget("agents")
            agents.next = Reading(lines: [Line("1 · 84%")], rows: [Row("Claude week", value, fraction: 0.84)])
            return fixture.store.add(agents).label
        }
        XCTAssertFalse(label("84%, on track 98%").runsOut)
        XCTAssertTrue(label("84%, runs short, on track 50%").runsOut)
        XCTAssertEqual(label("84%, runs short, on track 50%").spoken, "Claude week 84%, may run out before it resets, on track 50%")
    }
}
