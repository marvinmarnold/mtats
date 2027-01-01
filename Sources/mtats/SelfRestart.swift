// SPDX-License-Identifier: MIT
import AppKit

/// What the panel and Settings leave in memory goes only with the process. So after they were used the app starts
/// a new copy of itself and goes, once for each use, when nobody is looking (ADR-0014). Only the graph points are handed over.
final class SelfRestart {
    static let file = FileManager.default.temporaryDirectory.appendingPathComponent((Bundle.main.bundleIdentifier ?? "mtats") + ".restart")
    private var timer: Timer?

    /// The panel or Settings closed. `restartAfterQuiet` is the seconds without input that count as nobody looking, 0 for never.
    func used(busy: @escaping () -> Bool, restart: @escaping () -> Void) {
        let quiet = UserDefaults.standard.object(forKey: "restartAfterQuiet") == nil ? 60 : UserDefaults.standard.double(forKey: "restartAfterQuiet")
        timer?.invalidate()
        guard Bundle.main.bundleURL.pathExtension == "app", quiet > 0 else { return } // never a test run
        arm(quiet) { [weak self] in
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: .max)!)
            guard let wait = Self.wait(idle: idle, quiet: quiet, displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0, busy: busy()) else { restart(); return nil }
            return wait
        }
    }

    private func arm(_ seconds: TimeInterval, _ look: @escaping () -> TimeInterval?) {
        timer = Timer.scheduledTimer(withTimeInterval: max(seconds, 1), repeats: false) { [weak self] _ in
            if let wait = look() { self?.arm(wait, look) }
        }
        timer?.tolerance = seconds / 10
    }

    /// The seconds until the next look, or nil to restart now.
    static func wait(idle: TimeInterval, quiet: TimeInterval, displayAsleep: Bool, busy: Bool) -> TimeInterval? {
        if busy || displayAsleep { return 60 }
        return idle < quiet ? quiet - idle : nil
    }

    /// Asks `finished` twice a second, 10 s long. `done` hears whether it came true.
    static func await(_ finished: @escaping () -> Bool, tries: Int = 20, pause: TimeInterval = 0.5, done: @escaping (Bool) -> Void) {
        if finished() || tries == 0 { return done(finished()) }
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) { Self.await(finished, tries: tries - 1, pause: pause, done: done) }
    }

    /// Starts the new copy. The process ends once that has finished launching, or else ends it and calls `failed`.
    static func startAnew(handing samples: [String: [Sample]], failed: @escaping () -> Void) {
        hand(samples)
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        // Not `execv`: on macOS 26 the item then never comes back.
        let configuration = NSWorkspace.OpenConfiguration()
        (configuration.createsNewApplicationInstance, configuration.activates, configuration.arguments) = (true, false, Array(CommandLine.arguments.dropFirst()))
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, _ in
            DispatchQueue.main.async {
                Self.await({ app?.isFinishedLaunching == true && app?.isTerminated == false }, tries: app == nil ? 0 : 20) { launched in
                    if launched { exit(0) }
                    app?.forceTerminate()
                    try? FileManager.default.removeItem(at: file)
                    NSLog("mtats: could not start itself anew")
                    failed()
                }
            }
        }
    }

    static func hand(_ samples: [String: [Sample]], to file: URL = SelfRestart.file) {
        try? FileManager.default.removeItem(at: file)
        FileManager.default.createFile(atPath: file.path, contents: try? JSONEncoder().encode(samples), attributes: [.posixPermissions: 0o600])
    }

    /// At launch: what a restart a moment ago handed over, or nil when none started this process. The file goes. It is
    /// read only as this user's own file of mode 0600, never through a link.
    static func take(_ file: URL = SelfRestart.file, now: Date = Date()) -> [String: [Sample]]? {
        defer { unlink(file.path) }
        var info = stat()
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fstat(descriptor, &info) == 0, info.st_uid == getuid(), info.st_mode == S_IFREG | 0o600,
              Int(now.timeIntervalSince1970) - info.st_mtimespec.tv_sec < 60, let data = try? handle.readToEnd() else { return nil }
        return try? JSONDecoder().decode([String: [Sample]].self, from: data)
    }

    /// Whether another copy of this bundle runs and has finished launching, so is the older one.
    static var isSecondCopy: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").contains {
            $0 != .current && $0.bundleURL?.path == Bundle.main.bundleURL.path && $0.isFinishedLaunching && !$0.isTerminated
        }
    }
}
