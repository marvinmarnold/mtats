// SPDX-License-Identifier: MIT
import AppKit
import Darwin
import MTatsPluginKit
import Sparkle
import SwiftUI
import XCTest
@testable import CPUCore
@testable import GPUCore
@testable import mtats
@testable import NetworkCore
@testable import RAMCore

/// A menu bar label on white, at its own size, as the light bar draws it.
private final class LabelView: NSView {
    private let label: WidgetLabel
    init(_ label: WidgetLabel) {
        self.label = label
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: label.size.width.rounded(.up), height: label.size.height.rounded(.up))))
        appearance = NSAppearance(named: .aqua)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        label.draw(at: .zero, scale: window?.backingScaleFactor ?? 2)
    }
}

/// The host's drawing, from fixed values and with no store.
final class WidgetViewsTests: XCTestCase {
    private func host(_ view: some View) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(view.background(Color.white)))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func picture(_ view: some View) throws -> Data {
        let host = host(view)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    private func picture(_ view: NSView) throws -> Data {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    private func label(_ lines: [Line], icon: String? = "cpu", severity: Severity = .normal) -> LabelView {
        LabelView(WidgetLabel(icon: icon, lines: lines, severity: severity))
    }

    func test_onlyThePercentOfAWeekThatRunsOutIsColoured() throws {
        func week(_ text: String, _ runsOut: Bool) throws -> Data {
            try picture(LabelView(WidgetLabel(icon: nil, lines: [Line(text)], severity: .normal, runsOut: runsOut)))
        }
        XCTAssertNotEqual(try week("3 · 84% · 1.2M", true), try week("3 · 84% · 1.2M", false))
        XCTAssertEqual(try week("● 1  3", true), try week("● 1  3", false), "no percent")
        XCTAssertNotEqual(try week("● 1  3 · 84%", true), try week("● 1  3 · 84%", false), "coloured while somebody waits")
    }

    /// The hue of the most coloured pixel a label draws, 0 to 1: orange is near 0.09, yellow near 0.13.
    private func hue(_ lines: [Line], severity: Severity) throws -> CGFloat {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: picture(label(lines, severity: severity))))
        var best: (weight: CGFloat, hue: CGFloat) = (0, -1)
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let weight = color.saturationComponent * color.alphaComponent
                if weight > best.weight { best = (weight, color.hueComponent) }
            }
        }
        return best.hue
    }

    func test_label_isYellowForAWait_andStillOrangeForABusyLoad() throws {
        let waits = [Line("● 1  6")]
        XCTAssertEqual(try hue(waits, severity: .warning), 0.13, accuracy: 0.02)
        XCTAssertEqual(try hue([Line("80%")], severity: .warning), 0.085, accuracy: 0.02)
        XCTAssertNotEqual(try hue(waits, severity: .critical), 0.13, accuracy: 0.05, "critical stays red")
    }

    func test_label_saysWhoWaitsInWords_andStaysNarrow() {
        func make(_ text: String) -> WidgetLabel { WidgetLabel(icon: "terminal", lines: [Line(text)], severity: .warning) }
        let one = make("● 1  6 · 53% · 671k"), none = make("6 · 53% · 671k")
        XCTAssertEqual(one.waiting, "1 needs you")
        XCTAssertEqual(make("● 2  6").waiting, "2 need you")
        XCTAssertNil(none.waiting)
        XCTAssertEqual(one.spokenValue, "1 needs you, 6 · 53% · 671k, needs attention")
        XCTAssertLessThanOrEqual(one.size.width - none.size.width, 27)
    }

    func test_thirdLineAnd65thRow_areNotDrawn() throws {
        let lines = [Line("1", icon: "mtats.down"), Line("2", icon: "mtats.up"), Line("333333")]
        XCTAssertEqual(try picture(label(lines)), try picture(label(Array(lines.prefix(2)))))
        XCTAssertNotEqual(try picture(label(lines)), try picture(label(Array(lines.prefix(1)))), "the second is drawn")
        let rows = (1...65).map { Row("Row \($0)", "\($0)") }
        XCTAssertEqual(try picture(PanelRows(rows: rows)), try picture(PanelRows(rows: Array(rows.prefix(64)))))
        XCTAssertNotEqual(try picture(PanelRows(rows: rows)), try picture(PanelRows(rows: Array(rows.prefix(63)))), "the 64th is drawn")
    }

    func test_unknownIcon_drawsNothing() throws {
        let none = try picture(label([Line("5%")], icon: nil))
        XCTAssertEqual(try picture(label([Line("5%")], icon: "mtats.none")), none)
        XCTAssertEqual(try picture(label([Line("5%")], icon: "no.such.symbol")), none)
        XCTAssertNotEqual(try picture(label([Line("5%")])), none)
        XCTAssertNotEqual(try picture(label([Line("5%")], icon: "mtats.down")), none)
        XCTAssertNotEqual(try picture(label([Line("5%")], icon: "mtats.gpu")), none)
    }

    func test_oneLineLabel_hasOneWidthAt5_50And100Percent() throws {
        var widths: [CGFloat] = []
        var drawings: Set<Data> = []
        for text in ["  5%", " 50%", "100%"] {
            widths.append(label([Line(text)]).frame.width)
            drawings.insert(try picture(label([Line(text)])))
        }
        XCTAssertEqual(Set(widths).count, 1, "widths at 5%, 50% and 100%: \(widths)")
        XCTAssertEqual(drawings.count, 3, "the value did not reach the view")
    }

    /// The role and every text of each element of the accessibility tree under `element`. SwiftUI's own nodes are
    /// not declared as `NSAccessibilityProtocol`, so each question is put by name.
    private func tree(_ element: Any) -> [String] {
        guard let element = element as? NSObject else { return [] }
        func ask(_ name: String) -> Any? {
            element.responds(to: NSSelectorFromString(name)) ? element.perform(NSSelectorFromString(name))?.takeUnretainedValue() : nil
        }
        let own = ["accessibilityRole", "accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { ask($0) as? String }
        return own + ((ask("accessibilityChildren") as? [Any]) ?? []).flatMap(tree)
    }

    /// SwiftUI builds that tree only when an assistive client asks for it, which this stands in for.
    private func setAssistiveClient(_ on: Bool) {
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"),
                                     with: on as NSNumber, with: "AXEnhancedUserInterface")
    }

    /// Never started: no request is made and no window opens.
    private func waitingUpdate() -> UpdateControls {
        let driver = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        let reminder = UpdateReminder {}
        reminder.willShow(updaterShowsIt: false)
        return UpdateControls(updater: updater, reminder: reminder)
    }

    private typealias Section = (name: String, icon: String, rows: [Row])

    private func panel(_ sections: [Section], updates: UpdateControls?, maxHeight: CGFloat = 2000) -> some View {
        PanelFrame(updates: updates?.reminder, checkForUpdates: {}, openSettings: {}, quit: {}, maxHeight: maxHeight) {
            ForEach(sections, id: \.name) { PanelSection(title: $0.name, icon: $0.icon, rows: $0.rows) }
        }
    }

    private func read(_ view: some View) -> [String] {
        setAssistiveClient(true)
        defer { setAssistiveClient(false) }
        let view = host(view)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        return tree(view)
    }

    /// What an assistive client reads in the panel of one widget's rows, with an update waiting.
    private func panelTree(_ name: String, _ icon: String, _ rows: [Row]) -> [String] {
        read(panel([(name, icon, rows)], updates: waitingUpdate()))
    }

    private func assertHolds(_ found: [String], _ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in texts {
            XCTAssertTrue(found.contains(text), "no '\(text)' in \(found)", file: file, line: line)
        }
    }

    func test_settings_holdsTheHelpRowAndARefusedBundle_andNoDiagnosticsTab() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let builtIn = root.appendingPathComponent("builtin"), user = root.appendingPathComponent("user")
        try FileManager.default.createDirectory(at: user.appendingPathComponent("Unsigned.bundle/Contents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: builtIn, withIntermediateDirectories: true)
        let defaults = temporaryDefaults(), loader = PluginLoader(defaults: defaults)
        _ = loader.loadAll(builtInDirectory: builtIn, userDirectory: user, warnBeforeFirstThirdPartyLoad: { _ in false })
        let settings = SettingsStore(defaults: defaults)
        let found = read(SettingsView(settings: settings, loader: loader, store: WidgetStore(settings: settings), updateControls: nil, onToggle: {}))
        assertHolds(found, [loader.diagnosticMessages[0]])
        if #available(macOS 26, *) {
            assertHolds(found, ["Open Menu Bar Settings…", "Nothing in the menu bar?",
                                "macOS may be hiding mtats, or the app that first started it, such as Terminal."])
        }
        XCTAssertFalse(found.contains("Diagnostics"))
    }

    /// The CI look clicks the first element that reads a widget's name, and expects the widget to switch.
    func test_settings_theFirstElementThatReadsAWidgetsNameIsItsSwitch() {
        let defaults = temporaryDefaults(), settings = SettingsStore(defaults: defaults), store = WidgetStore(settings: settings)
        let widget = CountingWidget("GPU")
        widget.next = Reading(lines: [Line("5%")], load: 0.5)
        _ = store.add(widget)
        let found = read(SettingsView(settings: settings, loader: PluginLoader(defaults: defaults), store: store, updateControls: nil, onToggle: {}))
        let first = found.firstIndex(of: "GPU") ?? 0
        XCTAssertEqual(found.indices.contains(first - 1) ? found[first - 1] : "", "AXCheckBox", "\(found)")
        assertHolds(found, ["Text", "Bar", "Graph"])
    }

    func test_settings_theOtherPages_holdTheirSettings() {
        let defaults = temporaryDefaults(), settings = SettingsStore(defaults: defaults), store = WidgetStore(settings: settings)
        _ = store.add(CountingWidget("agents"))
        func found(_ page: String) -> [String] {
            read(SettingsView(settings: settings, loader: PluginLoader(defaults: defaults), store: store, updateControls: nil, onToggle: {}, page: page))
        }
        assertHolds(found("agents"), ["Show in the menu bar"])
        assertHolds(found("general"), ["Launch at login", "Look up public IP", "Quit mtats"])
    }

    func test_panel_holdsItsSectionsInOrder_theUpdateRowAndTheThreeFooterButtons() {
        let names = ["CPU", "Memory", "Network", "GPU"]
        let found = read(panel(names.map { ($0, "cpu", [Row("row of \($0)", "1")]) }, updates: waitingUpdate()))
        assertHolds(found, names + ["Update available", "Settings…", "Check for Updates…", "Quit"])
        XCTAssertEqual(found.filter(names.contains), names)
    }

    func test_panel_withManyRows_isNoHigherThanItsLimit_andKeepsItsFooter() {
        let rows = (1...35).map { Row("Row \($0)", "\($0)") }
        let sections: [Section] = [("CPU", "cpu", rows), ("Memory", "memorychip", rows)]
        XCTAssertLessThanOrEqual(host(panel(sections, updates: nil, maxHeight: 400)).fittingSize.height, 400)
        assertHolds(read(panel(sections, updates: nil, maxHeight: 400)), ["Settings…", "Quit"])
    }

    func test_panel_withFewRows_isAsHighAsTheyAre() {
        let sections: [Section] = [("CPU", "cpu", [Row("Core 1", "1")])]
        let height = host(panel(sections, updates: nil, maxHeight: 2000)).fittingSize.height
        XCTAssertLessThan(height, 150)
        XCTAssertEqual(height, host(panel(sections, updates: nil, maxHeight: 700)).fittingSize.height)
    }

    func test_panel_fromAFixedReading_withAnUpdateWaiting_holdsTheUpdateRowABarANoteAndTheSettingsLink() {
        let found = panelTree("CPU", "cpu", [Row("Core 1", " 80%", fraction: 0.8), Row("", "A note across the panel")])
        assertHolds(found, ["CPU", "Update available", "Core 1", " 80%", "A note across the panel", "Settings…", "AXProgressIndicator"])
    }

    func test_panel_memorysDropdown_holdsItsRowsTheUpdateRowAndTheSettingsLink() throws {
        let rows = try reading(golden("ram/in-gb")).rows
        XCTAssertEqual(rows.count, 6)
        assertHolds(panelTree("Memory", "memorychip", rows),
                    ["Memory", "Update available", "Settings…", "AXProgressIndicator"] + rows.flatMap { [$0.label, $0.value] })
    }

    func test_panel_gpusDropdown_holdsItsRowsTheUpdateRowAndTheSettingsLink() throws {
        for name in ["gpu/half-way-37-5", "gpu/not-reported"] {
            let rows = try reading(golden(name)).rows
            XCTAssertEqual(rows.count, name.hasSuffix("not-reported") ? 2 : 1, name)
            let found = panelTree("GPU", "mtats.gpu", rows)
            assertHolds(found, ["GPU", "Update available", "Settings…"] + rows.flatMap { [$0.label, $0.value] }.filter { !$0.isEmpty })
            XCTAssertFalse(found.contains("AXProgressIndicator"), "GPU has no bar: \(found)")
        }
    }

    func test_panel_networksDropdown_holdsItsRowsTheUpdateRowAndTheSettingsLink() throws {
        let rows = try reading(golden("network/longer-interval")).rows
        XCTAssertEqual(rows.count, 5)
        assertHolds(panelTree("Network", "network", rows),
                    ["Network", "Update available", "Settings…"] + rows.flatMap { [$0.label, $0.value] })
    }

    /// Network's arrows stand in one column, whatever the two rates are.
    func test_labelsArrows_standInOneColumn_withRatesOfDifferentWidths() throws {
        let host = label([Line("  0.0 B/s  ", icon: "mtats.down"), Line("888.8 MB/s ", icon: "mtats.up")], icon: "network")
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        /// The first and last pixel column that holds the arrow of this colour, the blue one or the orange one.
        func columns(_ isArrow: (NSColor) -> Bool) -> [Int] {
            let found = (0..<bitmap.pixelsWide).filter { x in
                (0..<bitmap.pixelsHigh).contains { y in bitmap.colorAt(x: x, y: y).map(isArrow) ?? false }
            }
            return [found.first ?? -1, found.last ?? -1]
        }
        let blue = columns { $0.blueComponent - $0.redComponent > 0.5 }
        let orange = columns { $0.redComponent - $0.blueComponent > 0.5 }
        XCTAssertGreaterThanOrEqual(blue[0], 0, "no blue arrow")
        // A pixel of play for the two glyphs' own edges; rows aligned otherwise stand many pixels apart.
        for (down, up) in zip(blue, orange) { XCTAssertLessThanOrEqual(abs(down - up), 1, "blue \(blue), orange \(orange)") }
    }

    // MARK: - Golden readings and pictures

    private var goldenFolder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Golden")
    }

    private func golden(_ name: String) -> URL { goldenFolder.appendingPathComponent("\(name).json") }

    /// The reading that a widget's own function makes of one golden case; the folder names the widget.
    private func reading(_ url: URL) throws -> Reading {
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let input = try XCTUnwrap(file["input"] as? [String: Any])
        let sample = input["sample"] as? [String: Any]
        switch url.deletingLastPathComponent().lastPathComponent {
        case "ram":
            guard let sample else { return RAMWidget.reading(nil) }
            func number(_ key: String) throws -> UInt64 { try XCTUnwrap(sample[key] as? UInt64, key) }
            var stats = vm_statistics64()
            stats.wire_count = natural_t(try number("wired_pages"))
            stats.active_count = natural_t(try number("active_pages"))
            stats.inactive_count = natural_t(try number("inactive_pages"))
            stats.compressor_page_count = natural_t(try number("compressed_pages"))
            stats.free_count = natural_t(try number("free_pages"))
            return RAMWidget.reading(RAMWidget.snapshot(stats: stats, pageSize: try number("page_size"),
                                                            totalPhysicalBytes: try number("total_bytes")))
        case "gpu":
            let percent = sample?["device_utilization_percent"] as? NSNumber
            let statistics: [String: Any] = percent.map { ["Device Utilization %": $0] } ?? [:]
            return GPUWidget.reading(utilization: GPUWidget.utilization(fromPerformanceStatistics: statistics))
        case "network":
            guard let sample else {
                return NetworkWidget.reading(previous: nil, current: [:], seconds: 0, localAddress: nil, publicIP: nil, lookup: false, names: [:])
            }
            let interfaces = try XCTUnwrap(sample["interfaces"] as? [[String: Any]])
            func counters(_ key: String) -> Counters {
                interfaces.reduce(into: [:]) { found, interface in
                    guard let bytes = interface[key] as? [String: UInt64] else { return }
                    found[interface["name"] as! String] = (bytes["rx_bytes"]!, bytes["tx_bytes"]!)
                }
            }
            return NetworkWidget.reading(previous: counters("before"), current: counters("after"),
                                         seconds: (sample["seconds"] as! NSNumber).doubleValue,
                                         localAddress: sample["local_address"] as? String, publicIP: sample["public_address"] as? String,
                                         lookup: sample["lookup"] as! Bool, names: sample["names"] as! [String: String])
        default:
            guard let cores = input["cores"] as? [[String: [UInt32]]] else { return CPUWidget.reading(previous: nil, current: []) }
            func load(_ ticks: [UInt32]) -> host_cpu_load_info {
                var info = host_cpu_load_info()
                info.cpu_ticks = (ticks[0], ticks[1], ticks[2], ticks[3])
                return info
            }
            return CPUWidget.reading(previous: cores.map { load($0["before"]!) }, current: cores.map { load($0["after"]!) })
        }
    }

    /// The host's label and panel for every golden case of the converted widgets, drawn from the data and never
    /// from this Mac. Does nothing unless MTATS_GOLDEN_PICTURES names a folder.
    func test_writesPicturesOfTheGoldenCasesWhenAskedTo() throws {
        guard let path = ProcessInfo.processInfo.environment["MTATS_GOLDEN_PICTURES"], !path.isEmpty else { return }
        let target = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        for (folder, title, icon) in [("cpu", "CPU", "cpu"), ("ram", "Memory", "memorychip"), ("gpu", "GPU", "mtats.gpu"),
                                      ("network", "Network", "network")] {
            let cases = try FileManager.default.contentsOfDirectory(at: goldenFolder.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            for url in cases where url.pathExtension == "json" {
                let reading = try reading(url)
                let name = "\(folder)-\(url.deletingPathExtension().lastPathComponent)"
                try picture(label(reading.lines, icon: icon, severity: reading.severity))
                    .write(to: target.appendingPathComponent("\(name)-menu-bar.png"))
                try picture(panel([(title, icon, reading.rows)], updates: nil))
                    .write(to: target.appendingPathComponent("\(name)-dropdown.png"))
            }
        }
    }
}
