// SPDX-License-Identifier: MIT
import AppKit
import Foundation
import Sparkle

/// Info.plist's `LSEnvironment` asks malloc to save memory; it has read this by now, and no helper is to inherit it.
unsetenv("MallocSpaceEfficient")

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
// A redirected stdout is fully buffered, and the scripts read their log while the app still runs.
if isSmokeTest || printsTicks { setbuf(stdout, nil) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // menu-bar only, no Dock icon

/// Read before anything writes a preference: an install that has any is not new. A test or a probe is not a person.
let isFirstLaunch = !StatusBarController.isHelper && !isSmokeTest && !printsTicks && (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]).isEmpty
let settings = SettingsStore()
let loader = PluginLoader()
/// SPIKE: the helper sits in Contents/Helpers and loads the app's own widgets.
let appBundle = StatusBarController.isHelper ? Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() : Bundle.main.bundleURL
let builtInDirectory = appBundle.appendingPathComponent("Contents/Resources/Plugins")
/// None in a smoke test: what it loads must not depend on the machine.
let userDirectory = isSmokeTest || StatusBarController.isHelper ? nil : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("mtats/Plugins")

/// Shown once, before a third-party plugin's code first runs: the person must be able to say no.
func warnBeforeFirstThirdPartyLoad(identity: String) -> Bool {
    // With no status item yet, the alert could open behind other windows and look like a stalled launch.
    NSApp.activate(ignoringOtherApps: true) // plain activate() wouldn't take focus from the frontmost app
    let alert = NSAlert()
    alert.messageText = "New third-party plugin"
    alert.informativeText = "A plugin signed by \"\(identity)\" wants to load for the first time. Third-party plugins run with the same access to your Mac as mtats itself."
    alert.addButton(withTitle: "Load")
    alert.addButton(withTitle: "Don't Load")
    return alert.runModal() == .alertFirstButtonReturn
}

let widgets = StatusBarController.isHelper && StatusBarController.spike == 4 ? [] : loader.loadAll(builtInDirectory: builtInDirectory, userDirectory: userDirectory, warnBeforeFirstThirdPartyLoad: warnBeforeFirstThirdPartyLoad)
if widgets.isEmpty {
    // Also the symptom of a second copy of the kit: the PluginEntry cast fails without an error (ADR-0005,
    // held by Scripts/check-bundle.sh). A plain `swift build` shares the kit but assembles no bundle.
    FileHandle.standardError.write("mtats: loaded zero widgets — the built-in widgets are bundles inside the app: build it with Scripts/package-app.sh (see ADR-0005).\n".data(using: .utf8)!)
}
// Held at top level for the process lifetime.
let updaterDelegate = UpdaterDelegate(defaults: .standard)
let userDriverDelegate = UserDriverDelegate()
let updaterController: SPUStandardUpdaterController? =
    UpdateChannel.isEnabled(infoDictionary: Bundle.main.infoDictionary, isSmokeTest: isSmokeTest) && !StatusBarController.isHelper
    ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: updaterDelegate, userDriverDelegate: userDriverDelegate)
    : nil
let updateControls = updaterController.map { UpdateControls(updater: $0.updater, reminder: userDriverDelegate.reminder) }
let store = WidgetStore(settings: settings, printsTicks: printsTicks)
let statusBar = StatusBarController(settings: settings, loader: loader, updateControls: updateControls, store: store)
if StatusBarController.isHelper {
    for widget in widgets { _ = store.add(widget) }
    SpikeHelper.run(statusBar)
    app.run()
}
statusBar.present(widgets: widgets)
if isFirstLaunch {
    UserDefaults.standard.set(true, forKey: "welcomed") // or a launch that stores nothing else would count as new again
    DispatchQueue.main.async { statusBar.openSettings(welcome: true) }
}

/// Opening mtats again opens Settings, reachable even when macOS hides every item behind the notch.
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
let reopenDelegate = ReopenDelegate()
app.delegate = reopenDelegate

if let index = CommandLine.arguments.firstIndex(where: { $0.hasPrefix("--smoke-test-exit-after=") }),
   let seconds = Double(CommandLine.arguments[index].split(separator: "=")[1]) {
    // The smoke test checks what loaded: a plugin that fails its PluginEntry cast leaves the process running.
    print("SMOKE_TEST_LOADED_WIDGET_IDS: \(widgets.map(\.id).sorted().joined(separator: ","))")
    print("SMOKE_TEST_LOADED_WIDGET_NAMES: \(widgets.sorted { $0.id < $1.id }.map { "\($0.id)=\($0.displayName)" }.joined(separator: ","))")
    for message in loader.diagnosticMessages {
        print("SMOKE_TEST_DIAGNOSTIC: \(message)")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { app.terminate(nil) }
}

app.run()
