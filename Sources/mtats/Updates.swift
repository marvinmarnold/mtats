// SPDX-License-Identifier: MIT
import AppKit
import Combine
import Sparkle

public enum UpdateChannel {
    static let key = "receiveBetaUpdates"

    /// Until the box is changed, an install with the old `updateChannel beta` setting counts as ticked.
    public static func receivesBeta(defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) != nil ? defaults.bool(forKey: key) : defaults.string(forKey: "updateChannel") == "beta"
    }

    /// The channels of the one feed, besides the default one that every install reads.
    public static func allowedChannels(defaults: UserDefaults) -> Set<String> {
        receivesBeta(defaults: defaults) ? ["beta"] : []
    }

    /// Debug packages carry no SUFeedURL; the smoke test must make no network requests.
    public static func isEnabled(infoDictionary: [String: Any]?, isSmokeTest: Bool) -> Bool {
        guard !isSmokeTest, let feed = infoDictionary?["SUFeedURL"] as? String else { return false }
        return !feed.isEmpty
    }
}

final class UpdaterDelegate: NSObject, SPUUpdaterDelegate {
    private let defaults: UserDefaults
    init(defaults: UserDefaults) { self.defaults = defaults }
    /// An update is downloaded and installs when the app quits: a restart must not be that quit.
    private(set) static var hasStaged = false
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock: @escaping () -> Void) -> Bool {
        Self.hasStaged = true
        return false
    }
    func allowedChannels(for updater: SPUUpdater) -> Set<String> { UpdateChannel.allowedChannels(defaults: defaults) }
}

/// An update the updater was told not to show: a row says that it waits, and nothing comes to the front.
public final class UpdateReminder: ObservableObject {
    @Published public internal(set) var updateAvailable = false
    private let activate: () -> Void
    init(activate: @escaping () -> Void) { self.activate = activate }

    /// LSUIElement apps aren't frontmost; without activating, Sparkle's window opens behind others.
    func willShow(updaterShowsIt: Bool) {
        if updaterShowsIt { activate() }
        updateAvailable = !updaterShowsIt
    }
}

final class UserDriverDelegate: NSObject, SPUStandardUserDriverDelegate {
    // plain activate() is cooperative and loses to the frontmost app
    let reminder = UpdateReminder { NSApp.activate(ignoringOtherApps: true) }
    var supportsGentleScheduledUpdateReminders: Bool { true }

    // A scheduled update that is not in immediate focus would interrupt whatever the person is doing.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }
    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        reminder.willShow(updaterShowsIt: handleShowingUpdate)
    }
    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { reminder.updateAvailable = false }
    func standardUserDriverWillFinishUpdateSession() { reminder.updateAvailable = false }
}

public final class UpdateControls: ObservableObject {
    @Published public private(set) var canCheckForUpdates = false
    public let reminder: UpdateReminder
    private let updater: SPUUpdater
    private var cancellable: AnyCancellable?

    init(updater: SPUUpdater, reminder: UpdateReminder) {
        self.updater = updater
        self.reminder = reminder
        cancellable = updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
    }

    /// A check or an update is under way, one waits for the person, or one waits for the quit.
    var isBusy: Bool { updater.sessionInProgress || reminder.updateAvailable || UpdaterDelegate.hasStaged }

    public func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true) // plain activate() is cooperative and loses to the frontmost app
        updater.checkForUpdates()
    }

    public var automaticallyChecks: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); updater.automaticallyChecksForUpdates = newValue }
    }
}
