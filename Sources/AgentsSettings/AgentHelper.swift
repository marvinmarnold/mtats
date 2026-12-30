// SPDX-License-Identifier: MIT
// The helper inside the app, and the copy of it that Set up installs.
import Foundation

public enum AgentHelper {
    /// A test copy must not touch the real settings.
    static var isRealApp: Bool { Bundle.main.bundleIdentifier == "com.mtats.app" }
    static var bundled: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mtats-agent") }
    static var installed: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("mtats/bin/mtats-agent")
    }

    /// Run off the main thread. What it said, errors included.
    static func run(_ arguments: [String]) -> (ok: Bool, words: String) {
        let process = Process(), pipe = Pipe()
        (process.executableURL, process.arguments) = (bundled, arguments)
        (process.standardOutput, process.standardError) = (pipe, pipe)
        do { try process.run() } catch { return (false, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// After an update of the app the installed copy is old. It is never installed here, only replaced.
    public static func updateInstalledCopy() {
        guard isRealApp, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        DispatchQueue.global(qos: .utility).async {
            let files = FileManager.default
            guard files.fileExists(atPath: installed.path), !files.contentsEqual(atPath: installed.path, andPath: bundled.path) else { return }
            _ = run(["setup", "--copy"])
        }
    }
}
