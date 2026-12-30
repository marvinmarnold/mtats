// Tests/mtatsTests/SettingsStoreTests.swift
// SPDX-License-Identifier: MIT
import XCTest
import Combine
@testable import mtats

final class SettingsStoreTests: XCTestCase {
    func test_newWidgetDefaultsToEnabled() {
        let store = SettingsStore(defaults: temporaryDefaults())
        XCTAssertTrue(store.isEnabled(widgetID: "cpu"))
    }

    func test_diskAndBatteryAreOffUntilSwitchedOn() {
        let store = SettingsStore(defaults: temporaryDefaults())
        XCTAssertFalse(store.isEnabled(widgetID: "disk"))
        XCTAssertFalse(store.isEnabled(widgetID: "battery"))
        store.setEnabled(true, widgetID: "disk")
        XCTAssertTrue(store.isEnabled(widgetID: "disk"))
    }

    func test_agentsIsOnByDefault_onAFreshInstall() {
        let fresh = SettingsStore(defaults: temporaryDefaults())
        XCTAssertTrue(fresh.isAdded("agents") && fresh.isEnabled(widgetID: "agents"))
    }

    func test_agentsStaysOnForWhoHadIt() {
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: "widget.agents.enabled")
        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.isAdded("agents") && store.isEnabled(widgetID: "agents"))
    }

    func test_agentsStaysOffForWhoSwitchedItOffOrRemovedIt() {
        let defaults = temporaryDefaults()
        defaults.set(false, forKey: "widget.agents.enabled")
        XCTAssertFalse(SettingsStore(defaults: defaults).isEnabled(widgetID: "agents"))
        let removed = SettingsStore(defaults: temporaryDefaults())
        removed.setAdded(false)
        XCTAssertFalse(removed.isAdded("agents") || removed.isEnabled(widgetID: "agents"))
    }

    func test_agentsAddedIsNotTheSameAsSwitchedOn() {
        let store = SettingsStore(defaults: temporaryDefaults())
        store.setEnabled(false, widgetID: "agents")
        XCTAssertTrue(store.isAdded("agents"))
        XCTAssertFalse(store.isEnabled(widgetID: "agents"))
        store.setAdded(false)
        XCTAssertFalse(store.isAdded("agents") || store.isEnabled(widgetID: "agents"))
        store.setAdded(true)
        XCTAssertTrue(store.isAdded("agents") && store.isEnabled(widgetID: "agents"))
    }

    // The key hangs on the widget's id, which stays `ram` whatever the widget is called.
    func test_storedRamSwitch_stillApplies() {
        for stored in [false, true] {
            let defaults = temporaryDefaults()
            defaults.set(stored, forKey: "widget.ram.enabled")
            XCTAssertEqual(SettingsStore(defaults: defaults).isEnabled(widgetID: "ram"), stored)
        }
    }

    func test_disablingAWidget_persists() {
        let defaults = temporaryDefaults()
        let store = SettingsStore(defaults: defaults)
        store.setEnabled(false, widgetID: "cpu")
        XCTAssertFalse(store.isEnabled(widgetID: "cpu"))
        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.isEnabled(widgetID: "cpu"))
    }

    func test_refreshIntervalDefaultsToTwoSeconds() {
        XCTAssertEqual(SettingsStore(defaults: temporaryDefaults()).refreshInterval, 2)
    }

    func test_speeds_areExactly1_2And5() {
        XCTAssertEqual(SettingsStore.speeds, [1, 2, 5])
    }

    func test_storedSpeeds_0_5_1_5And3_readAs1_2And5() {
        let defaults = temporaryDefaults()
        for (stored, read) in [(0.5, 1.0), (1.5, 2), (3, 5), (2.5, 5), (4.5, 5), (1, 1), (2, 2), (5, 5)] {
            defaults.set(stored, forKey: "refreshInterval")
            XCTAssertEqual(SettingsStore(defaults: defaults).refreshInterval, read, "stored \(stored)")
        }
    }

    func test_lookup_isOffWithNoStoredChoice() {
        XCTAssertFalse(SettingsStore(defaults: temporaryDefaults()).publicIPLookupEnabled)
    }

    func test_lookup_storedTrue_staysOn() {
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: "publicIPLookupEnabled")
        XCTAssertTrue(SettingsStore(defaults: defaults).publicIPLookupEnabled)
    }

    // SettingsStore is an ObservableObject that SwiftUI views observe via @ObservedObject —
    // without publishing a change, a Settings UI showing e.g. "Refresh every 1.0s" stays
    // stale after the user moves the stepper, since nothing tells SwiftUI to re-render.
    func test_settingEnabled_publishesAChange() {
        let store = SettingsStore(defaults: temporaryDefaults())
        var fired = false
        let cancellable = store.objectWillChange.sink { fired = true }
        store.setEnabled(false, widgetID: "cpu")
        XCTAssertTrue(fired)
        cancellable.cancel()
    }

    func test_settingRefreshInterval_publishesAChange() {
        let store = SettingsStore(defaults: temporaryDefaults())
        var fired = false
        let cancellable = store.objectWillChange.sink { fired = true }
        store.refreshInterval = 2.0
        XCTAssertTrue(fired)
        cancellable.cancel()
    }

    func test_settingPublicIPLookupEnabled_publishesAChange() {
        let store = SettingsStore(defaults: temporaryDefaults())
        var fired = false
        let cancellable = store.objectWillChange.sink { fired = true }
        store.publicIPLookupEnabled = false
        XCTAssertTrue(fired)
        cancellable.cancel()
    }
}

final class CompactMenuBarSettingTests: XCTestCase {
    func test_compactMenuBar_hasNoChoiceUntilMade_andPersistsBoth() {
        let defaults = temporaryDefaults()
        let store = SettingsStore(defaults: defaults)
        XCTAssertNil(store.compactMenuBar)
        for choice in [true, false] {
            store.compactMenuBar = choice
            XCTAssertEqual(SettingsStore(defaults: defaults).compactMenuBar, choice)
        }
    }

    // Beta testers who turned on rc.1/rc.2's "Combine" toggle keep their choice.
    func test_compactMenuBar_honoursTheEarlierCombineSetting_untilAutomaticIsChosen() {
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: "combineMenuBarItems")
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.compactMenuBar, true)
        store.compactMenuBar = nil
        XCTAssertNil(SettingsStore(defaults: defaults).compactMenuBar)
    }
}
