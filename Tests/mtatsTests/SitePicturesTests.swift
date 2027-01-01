// SPDX-License-Identifier: MIT
import AgentsCore
import AppKit
import CPUCore
import GPUCore
import MTatsPluginKit
import NetworkCore
import RAMCore
import Sparkle
import SwiftUI
import XCTest
@testable import mtats

/// Draws the site's pictures of the app's own views, offscreen, with this Mac's readings. It does nothing unless
/// MTATS_PICTURES names the folder to write into. MTATS_PICTURES_SECONDS is how long the widgets sample first.
final class SitePicturesTests: XCTestCase {
    /// The apps that may be named in a public picture: macOS, mtats and widely used tools. Every other row of a
    /// busy-apps list is left out, as it can tell what the person works on.
    static let nameable: Set<String> = ["mtats", "Finder", "Spotlight", "Dock", "SystemUIServer", "Control Center",
                                                "WindowManager", "Notification Center", "Terminal", "Safari", "Web pages (WebKit)",
                                                "mds_stores", "mdworker_shared", "launchd", "cfprefsd", "distnoted",
                                                "Google Chrome", "Xcode", "Visual Studio Code"]

    /// A widget without the rows that must not be shown: addresses, and apps that are not in `nameable`.
    private final class Public: MTatsWidget {
        let base: MTatsWidget
        var id: String { base.id }
        var displayName: String { base.displayName }
        var icon: String? { base.icon }
        var cadence: Cadence { base.cadence }
        init(_ base: MTatsWidget) { self.base = base }
        func sample(_ context: SampleContext) -> Reading? {
            guard var reading = base.sample(context) else { return nil }
            var inList = false
            reading.rows = reading.rows.filter { row in
                if row.label.isEmpty { inList = row.value.hasPrefix("Busiest apps") || row.value.hasPrefix("Apps using"); return true }
                if ["Local IP", "Public IP"].contains(row.label) { return false }
                return !inList || SitePicturesTests.nameable.contains(row.label)
            }
            return reading
        }
    }

    /// A row in Settings, which reads no more of a widget than its id and name.
    private final class Named: MTatsWidget {
        let id, displayName: String
        let icon: String? = nil
        init(_ id: String, _ displayName: String) { (self.id, self.displayName) = (id, displayName) }
        func sample(_ context: SampleContext) -> Reading? { nil }
    }

    /// Draws as the popover and the Settings window do in use: with the controls of a key window.
    final class KeyWindow: NSWindow {
        /// The pixels for each point that layers are drawn at, when not the display's own.
        var factor: CGFloat?
        override var backingScaleFactor: CGFloat { factor ?? super.backingScaleFactor }
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func write(_ view: some View, to url: URL) throws {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .environment(\.colorScheme, .dark).environment(\.controlActiveState, .key))
        let window = KeyWindow(contentRect: NSRect(x: -20000, y: -20000, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        let size = host.fittingSize
        window.setContentSize(size)
        window.orderFrontRegardless()
        wait(1.5)
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        image.size = size
        host.cacheDisplay(in: host.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
        window.orderOut(nil)
    }

    func test_drawTheSitePictures() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MTATS_PICTURES"], !path.isEmpty else { return }
        let folder = URL(fileURLWithPath: path)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)

        let settings = SettingsStore(defaults: temporaryDefaults())
        let store = WidgetStore(settings: settings)
        // The order of the app: that of the bundles' file names.
        let states = [Public(CPUWidget()), Public(NetworkWidget()), Public(RAMWidget())].map { store.add($0) }
        store.panel(isOpen: true)
        wait(environment["MTATS_PICTURES_SECONDS"].flatMap(Double.init) ?? 300)

        let reminder = UpdateReminder {}
        let driver = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
        let updates = UpdateControls(updater: SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil), reminder: reminder)
        for (state, name) in zip(states, ["cpu", "network", "memory"]) {
            // As one press in the app: the widget alone, and under CPU also Checkup, folded.
            let selection = PanelSelection()
            selection.folded = ["checkup"]
            let opened = BarLayout.opened([state.widget.id], shown: states.map(\.widget.id) + ["checkup"])
            print("PICTURE \(name): " + state.rows.map { "\($0.label)=\($0.value)" }.joined(separator: " | "))
            try write(PanelFrame(updates: updates, checkForUpdates: {}, openSettings: {}, quit: {}, maxHeight: 1000, selection: selection) {
                PanelSection(title: state.widget.displayName, icon: state.widget.icon, rows: state.rows, graph: state.graph,
                             id: state.widget.id, severity: state.label.severity)
                // Only its heading: Checkup is never made here, so that nothing of this Mac's is scanned.
                if opened.contains("checkup") { PanelSection(title: "Checkup", icon: "stethoscope", rows: [], id: "checkup") }
            }, to: folder.appendingPathComponent("\(name).png"))
        }

        // Every widget the app comes with. No update controls: the test has no version of its own to show.
        let widgets: [MTatsWidget] = [Named("agents", AgentsWidget().displayName), Named("battery", "Battery"), states[0].widget, Named("disk", "Disk"),
                                      GPUWidget(), states[1].widget, states[2].widget]
        let shownStore = WidgetStore(settings: settings)
        for widget in widgets { _ = shownStore.add(widget) }
        try write(SettingsView(settings: settings, loader: PluginLoader(defaults: temporaryDefaults()), store: shownStore, updateControls: nil,
                               onToggle: {}), to: folder.appendingPathComponent("settings.png"))
    }
}
