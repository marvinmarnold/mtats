// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import XCTest
@testable import mtats

/// A widget that notes every call and hands over what the test gave it.
final class CountingWidget: MTatsWidget {
    let id: String
    var displayName: String { id }
    let icon: String? = nil
    let cadence: Cadence
    var next: Reading?
    /// Runs while the widget is being called.
    var during: () -> Void = {}
    private(set) var calls: [SampleContext] = []
    init(_ id: String = "a", _ cadence: Cadence = .fast) { (self.id, self.cadence) = (id, cadence) }
    func sample(_ context: SampleContext) -> Reading? {
        calls.append(context)
        during()
        return next
    }
}

/// A store on throwaway preferences, with a Low Power Mode and a time that the test sets.
final class StoreFixture {
    let settings: SettingsStore
    private(set) var store: WidgetStore!
    var lowPower = false
    var now = Date(timeIntervalSinceReferenceDate: 0)

    init(_ test: XCTestCase) {
        settings = SettingsStore(defaults: test.temporaryDefaults())
        store = WidgetStore(settings: settings, lowPower: { [unowned self] in lowPower }, now: { [unowned self] in now })
    }

    func postSleep() { postWorkspace(NSWorkspace.screensDidSleepNotification) }
    func postWake() { postWorkspace(NSWorkspace.screensDidWakeNotification) }
    func setLowPower(_ on: Bool) {
        lowPower = on
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: ProcessInfo.processInfo)
    }
    private func postWorkspace(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
    }
}
