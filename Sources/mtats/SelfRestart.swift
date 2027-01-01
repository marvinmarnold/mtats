// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit

/// What the panel and Settings leave in memory goes only with the process. So after they were used the app starts
/// a new copy of itself and goes, once for each use, when nobody would notice (ADR-0014). The graphs and what the items say are handed over.
final class SelfRestart {
    private struct Held: Codable { let id: String; let reading: Reading?; let samples: [Sample] }
    private static let isApp = Bundle.main.bundleURL.pathExtension == "app" // never a test run
    private static let file = FileManager.default.temporaryDirectory.appendingPathComponent((Bundle.main.bundleIdentifier ?? "mtats") + ".restart")
    private var timer: Timer?

    /// The panel or Settings closed. `restartAfterQuiet` is the seconds without input that count as nobody looking, 0 for never.
    func used(store: WidgetStore, busy: @escaping () -> Bool) {
        let defaults = UserDefaults.standard
        let quiet = defaults.object(forKey: "restartAfterQuiet") == nil ? 60 : defaults.double(forKey: "restartAfterQuiet")
        timer?.invalidate()
        guard Self.isApp, quiet > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: min(max(quiet, 1), 10), repeats: true) { timer in
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: .max)!)
            let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
            if idle >= quiet || locked || CGDisplayIsAsleep(CGMainDisplayID()) != 0, !busy() {
                timer.invalidate() // once for each use
                Self.restart(store)
            }
        }
    }

    private static func restart(_ store: WidgetStore) {
        let held = store.states.map { state in let (reading, samples) = store.held(state); return Held(id: state.widget.id, reading: reading, samples: samples) }
        FileManager.default.createFile(atPath: file.path, contents: try? JSONEncoder().encode(held), attributes: [.posixPermissions: 0o600])
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        // Not `execv`: on macOS 26 the item then never comes back. The new process starts before this one goes.
        let configuration = NSWorkspace.OpenConfiguration()
        (configuration.createsNewApplicationInstance, configuration.activates, configuration.arguments) = (true, false, Array(CommandLine.arguments.dropFirst()))
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, _ in
            if app != nil { exit(0) } // not `terminate`: taking the items down would forget their places
            NSLog("mtats: could not start itself anew")
        }
    }

    /// At launch: takes what a restart a moment ago handed over, and deletes it.
    static func restore(_ store: WidgetStore) {
        guard isApp, let written = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return }
        defer { try? FileManager.default.removeItem(at: file) }
        guard -written.timeIntervalSinceNow < 60, let data = try? Data(contentsOf: file), let held = try? JSONDecoder().decode([Held].self, from: data) else { return }
        held.forEach { store.restore($0.id, $0.reading, $0.samples) }
    }
}
