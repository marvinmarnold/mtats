// Sources/mtats/main.swift
// SPDX-License-Identifier: MIT
import AppKit
import Foundation
import Sparkle
import UserNotifications
import AgentsSettings

/// Scripts/smoke-test.sh runs a copy of the app that has an identifier, and so preferences, of its own.
/// The flag must never run on the preferences of the real app, whoever passes it.
let isSmokeTest = CommandLine.arguments.contains { $0.hasPrefix("--smoke-test-exit-after=") }
if isSmokeTest {
    guard Bundle.main.bundleIdentifier?.hasSuffix(".smoke") == true else {
        FileHandle.standardError.write(Data("mtats: --smoke-test-exit-after needs a copy made by Scripts/smoke-copy.sh\n".utf8))
        exit(64)
    }
}
/// Scripts/ci/probe-app.sh asks for one line on each tick of the sampling clock.
let printsTicks = CommandLine.arguments.contains("--print-ticks")
// stdout is fully buffered (not line-buffered) once redirected to a file/pipe instead of
// a terminal — without this, the prints below wouldn't reach smoke-test.sh's log file
// until the process actually exits, but the script reads the log while still running.
if isSmokeTest || printsTicks { setbuf(stdout, nil) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // menu-bar only, no Dock icon

/// Read before anything writes a preference: an install that has any is not new.
let isFirstLaunch = !isSmokeTest && (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]).isEmpty
let settings = SettingsStore()
let loader = PluginLoader()
let builtInDirectory = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Plugins")
/// None in a smoke test: what it loads must not depend on the machine.
let userDirectory = isSmokeTest ? nil : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("mtats/Plugins")

/// spec §4.2: third-party plugins get a one-time warning naming the signing identity
/// before first load — shown synchronously, before that plugin's code ever runs. Returns
/// whether to proceed: a user who reads "runs with the same access to your Mac as mtats
/// itself" needs a real way to say no, not just an acknowledgement.
func warnBeforeFirstThirdPartyLoad(identity: String) -> Bool {
    // This fires before any status item exists — without activating, the alert can open
    // behind other windows and look like a stalled launch.
    NSApp.activate(ignoringOtherApps: true) // plain activate() wouldn't take focus from the frontmost app
    let alert = NSAlert()
    alert.messageText = "New third-party plugin"
    alert.informativeText = "A plugin signed by \"\(identity)\" wants to load for the first time. Third-party plugins run with the same access to your Mac as mtats itself."
    alert.addButton(withTitle: "Load")
    alert.addButton(withTitle: "Don't Load")
    return alert.runModal() == .alertFirstButtonReturn
}

let widgets = loader.loadAll(builtInDirectory: builtInDirectory, userDirectory: userDirectory, warnBeforeFirstThirdPartyLoad: warnBeforeFirstThirdPartyLoad)
if widgets.isEmpty {
    // Also the symptom of a second copy of the kit: the PluginEntry cast fails without an error (ADR-0005,
    // held by Scripts/check-bundle.sh). A plain `swift build` shares the kit but assembles no bundle.
    FileHandle.standardError.write("mtats: loaded zero widgets — the built-in widgets are bundles inside the app: build it with Scripts/package-app.sh (see ADR-0005).\n".data(using: .utf8)!)
}
// Held at top level for the process lifetime.
let updaterDelegate = UpdaterDelegate(defaults: .standard)
let userDriverDelegate = UserDriverDelegate()
let updaterController: SPUStandardUpdaterController? =
    UpdateChannel.isEnabled(infoDictionary: Bundle.main.infoDictionary, isSmokeTest: isSmokeTest)
    ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: updaterDelegate, userDriverDelegate: userDriverDelegate)
    : nil
let updateControls = updaterController.map { UpdateControls(updater: $0.updater, reminder: userDriverDelegate.reminder) }
let store = WidgetStore(settings: settings, printsTicks: printsTicks)
let statusBar = StatusBarController(settings: settings, loader: loader, updateControls: updateControls, store: store)
statusBar.present(widgets: widgets)
AgentHelper.updateInstalledCopy()
if isFirstLaunch {
    DispatchQueue.main.async { statusBar.openSettings(welcome: true) }
}

/// Opening mtats again (Spotlight, Finder, Dock-less relaunch) opens Settings, so Settings stays
/// reachable even when macOS hides every status item behind the notch.
final class ReopenDelegate: NSObject, NSApplicationDelegate {
    /// A `mtats://agent/<id>` link, from a terminal or anywhere else.
    func application(_ application: NSApplication, open urls: [URL]) {
        if !isSmokeTest, let url = urls.first { statusBar.opener.open(url) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBar.openSettings()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        statusBar.leaveMenuBar { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
/// A click on the daily summary (ADR-0011) opens the panel. Nothing here asks for the permission to notify.
final class NotificationClicks: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if response.notification.request.identifier == "com.mtats.agents.daily" { DispatchQueue.main.async { statusBar.showPanel(widgetID: "agents") } }
        done()
    }
    /// Without this a notification is not shown while mtats is the app in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done(.banner)
    }
}
let notificationClicks = NotificationClicks()
// A binary that is in no bundle has no notification centre.
if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = notificationClicks }

let reopenDelegate = ReopenDelegate()
app.delegate = reopenDelegate

if let index = CommandLine.arguments.firstIndex(where: { $0.hasPrefix("--smoke-test-exit-after=") }),
   let seconds = Double(CommandLine.arguments[index].split(separator: "=")[1]) {
    // spec §8 step 5's smoke test needs to assert plugins actually loaded, not just that the
    // process stayed alive — that's exactly the regression Task 10 found and fixed (every
    // plugin silently failing its PluginEntry cast while the process ran fine). A GUI
    // LSUIElement app has no console in normal use, so this output only appears here.
    print("SMOKE_TEST_LOADED_WIDGET_IDS: \(widgets.map(\.id).sorted().joined(separator: ","))")
    print("SMOKE_TEST_LOADED_WIDGET_NAMES: \(widgets.sorted { $0.id < $1.id }.map { "\($0.id)=\($0.displayName)" }.joined(separator: ","))")
    for message in loader.diagnosticMessages {
        print("SMOKE_TEST_DIAGNOSTIC: \(message)")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { app.terminate(nil) }
}

app.run()
