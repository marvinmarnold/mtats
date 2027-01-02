// SPDX-License-Identifier: MIT
import AgentOpen
import AppKit
import MTatsPluginKit
import Sparkle
import SwiftUI
import XCTest
@testable import AgentsCore
@testable import AgentsWidget
@testable import CheckupCore
@testable import CPUCore
@testable import GPUCore
@testable import NetworkCore
@testable import ProcessCore
@testable import RAMCore
@testable import mtats

/// One storyboard of `Scripts/film/`: what stands on screen at which time. Every step keeps what the ones before it
/// said and changes what it names. Readings are typed in; the app's own views draw them.
private struct Board: Decodable {
    /// "clip" (frames), "still" (one picture of each size), "section" (the agents section alone) or "card" (the link card).
    var kind: String
    /// Drawn only when named in MTATS_FILM_BOARDS.
    var later: Bool?
    var seconds: Double?
    var sizes: [String]?
    /// Menu bar items, left to right.
    var items: [String]?
    /// Panel rows left out, by their label or, for a note, the start of their words.
    var omit: [String]?
    /// The panel's sections by widget id, in the app's order, all folded but the open one. Without it, one for each item.
    var sections: [String]?
    /// CPU loads before the clip starts, in percent, spread over the graph's five minutes. With fewer than one a second,
    /// the points between are filled in; with one a second they are drawn as they are.
    var history: [Double]?
    var end: End?
    var tab: Tab?
    var headline: String?
    var steps: [Step]

    struct End: Decodable { var at: Double; var title, line: String }
    struct Tab: Decodable { var names: [String]; var front: String; var lines: [String] }
    struct Session: Decodable {
        var name, folder, state: String
        var waitingFor: String?
        var minutes: Double?
        /// How long it has waited for an answer, in minutes.
        var waited: Double?
        var subtasks: Int?
    }
    struct App: Decodable { var name: String; var cpu: Double }
    /// One process of the sample Mac, as Checkup would read it from the system.
    struct Process: Decodable {
        var path: String
        /// How long it has run, and held the Mac awake if it does.
        var minutes: Double
        var awake, network: Bool?
        var folder: String?
        var port: UInt16?
        var memoryMB, writtenGB: Double?
    }
    /// One line of the day file the score is counted from: its session's name, its project and its token counts.
    struct Turn: Codable { var s, p: String; var o, r, w: Double }
    /// Where the pointer arrives at the step's time, and how long it takes to get there.
    struct Cursor: Decodable { var item: String?; var panel, tab, frame: [Double]?; var hidden: Bool?; var move: Double? }
    struct Step: Decodable {
        var at: Double?
        var caption: String?
        var cpu, ram, gpu, down, up: Double?
        /// The CPU item: "text", "bar" or "graph".
        var look: String?
        var sessions: [Session]?
        /// The section the panel shows, "" when it is closed.
        var panel: String?
        var showsTab: Bool?
        /// What the terminal tab reads from here on, in place of the board's lines.
        var tabLines: [String]?
        /// The session whose row is chosen.
        var chosen: String?
        var apps: [App]?
        var cursor: Cursor?
        var processes: [Process]?
        /// Turns that finish at this step, on top of the day's turns so far.
        var turns: [Turn]?

        /// This step on top of the state before it.
        func over(_ old: Step) -> Step {
            var s = old
            s.at = at; s.cursor = cursor
            s.caption = caption ?? s.caption; s.cpu = cpu ?? s.cpu; s.ram = ram ?? s.ram; s.gpu = gpu ?? s.gpu
            s.down = down ?? s.down; s.up = up ?? s.up; s.look = look ?? s.look; s.sessions = sessions ?? s.sessions
            s.panel = panel ?? s.panel; s.showsTab = showsTab ?? s.showsTab; s.tabLines = tabLines ?? s.tabLines; s.chosen = chosen ?? s.chosen; s.apps = apps ?? s.apps
            s.processes = processes ?? s.processes; s.turns = turns.map { (s.turns ?? []) + $0 } ?? s.turns
            return s
        }
    }
}

/// The processes a board names, as the system calls would give them.
private struct SampleMac: CheckupSource {
    static let user: UInt32 = 501
    var processes: [Board.Process]
    var now: Date

    private func process(_ pid: Int32) -> Board.Process { processes[Int(pid) - 1] }
    private func born(_ p: Board.Process) -> Date { now.addingTimeInterval(-p.minutes * 60) }
    func table() -> [ProcessRecord] {
        processes.enumerated().map { i, p in
            ProcessRecord(pid: Int32(i + 1), ppid: 1, start: Int64(born(p).timeIntervalSince1970 * 1e6), uid: Self.user,
                          name: String(p.path.split(separator: "/").last ?? ""))
        }
    }
    func path(_ pid: Int32) -> String { process(pid).path }
    func workingDirectory(_ pid: Int32) -> String? { process(pid).folder.map { "/sample/" + $0 } }
    func usage(_ pid: Int32) -> Usage? {
        Usage(footprint: UInt64((process(pid).memoryMB ?? 0) * 1048576), written: UInt64((process(pid).writtenGB ?? 0) * 1e9))
    }
    func listeners(_ pid: Int32) -> [Listener] { process(pid).port.map { [Listener($0, isLocal: process(pid).network != true)] } ?? [] }
    func holds() -> [Hold] {
        processes.enumerated().filter { $0.element.awake == true }.map { Hold(pid: Int32($0.offset + 1), since: born($0.element)) }
    }
}

/// A state made ready to draw.
private struct Scene {
    var step: Board.Step
    var labels: [WidgetLabel] = []
    var widths: [CGFloat] = []
    var panel: CGImage?
}

/// Where things stand in a frame of one size, in pixels.
private struct Layout {
    let width, height: Int
    var tall: Bool { height > width }
    var scale: CGFloat { tall ? 3 : 2.8 }
    var barHeight: CGFloat { 24 * scale }
    var panelOrigin: CGPoint {
        CGPoint(x: tall ? (CGFloat(width) - Grid.width * scale) / 2 : CGFloat(width) - 110 - Grid.width * scale, y: barHeight + 6 * scale)
    }
    var itemsEnd: CGFloat { panelOrigin.x + Grid.width * scale }
    var tabScale: CGFloat { tall ? 1.75 : 2 }
    var tabRect: CGRect {
        let size = CGSize(width: 560 * tabScale, height: 300 * tabScale)
        return CGRect(x: tall ? (CGFloat(width) - size.width) / 2 : CGFloat(width) - 90 - size.width,
                      y: tall ? barHeight + 190 : (CGFloat(height) - size.height) / 2, width: size.width, height: size.height)
    }
}

/// Draws the storyboards, offscreen, from the app's own views. It does nothing unless MTATS_FILM names the folder to
/// write into. MTATS_FILM_BOARDS, a list with commas, picks storyboards by name.
final class FilmTests: XCTestCase {
    /// The apps that may be named in a public picture: macOS, mtats and widely used tools. Every other row of a
    /// busy-apps list is left out, as it can tell what the person works on.
    private static let nameable: Set<String> = ["mtats", "Finder", "Spotlight", "Dock", "SystemUIServer", "Control Center",
                                                        "WindowManager", "Notification Center", "Terminal", "Safari", "Web pages (WebKit)",
                                                        "mds_stores", "mdworker_shared", "launchd", "cfprefsd", "distnoted",
                                                        "Google Chrome", "Xcode", "Visual Studio Code"]

    /// Draws as the popover does in use: with the controls of a key window.
    private final class KeyWindow: NSWindow {
        /// The pixels for each point that layers are drawn at, when not the display's own.
        var factor: CGFloat?
        override var backingScaleFactor: CGFloat { factor ?? super.backingScaleFactor }
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardized
    private static let fps = 30.0
    private static let ink = NSColor(srgbRed: 0x15 / 255, green: 0x15 / 255, blue: 0x1A / 255, alpha: 1)
    private static let cream = NSColor(srgbRed: 0xF3 / 255, green: 0xEB / 255, blue: 0xD9 / 255, alpha: 1)
    private static let dark = NSAppearance(named: .darkAqua)!
    private var folder = URL(fileURLWithPath: "/")
    private lazy var updates: UpdateControls = {
        let reminder = UpdateReminder {}
        let driver = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
        return UpdateControls(updater: SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil), reminder: reminder)
    }()

    /// Every storyboard reads, whether or not it is drawn: this part starts no window.
    private func boards() throws -> [(name: String, board: Board)] {
        let folder = Self.root.appendingPathComponent("Scripts/film")
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.sorted().map {
            (String($0.dropLast(5)), try JSONDecoder().decode(Board.self, from: Data(contentsOf: folder.appendingPathComponent($0))))
        }
    }

    func test_drawTheFilm() throws {
        let all = try boards()
        let apps = Set(all.flatMap { $0.board.steps.compactMap(\.apps).joined().map(\.name) })
        let bundles = Set(all.flatMap { $0.board.steps.compactMap(\.processes).joined() }.filter { $0.path.contains(".app/") }
            .map { BusyApps.appName(path: $0.path, process: "") })
        XCTAssertEqual(apps.union(bundles).subtracting(Self.nameable), [], "may not be named")
        guard apps.union(bundles).isSubset(of: Self.nameable) else { return }
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MTATS_FILM"], !path.isEmpty else { return }
        folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = Self.dark

        let named = environment["MTATS_FILM_BOARDS"].map { $0.split(separator: ",").map(String.init) } ?? []
        for name in named { XCTAssert(all.contains { $0.name == name }, "no storyboard \(name)") }
        for (name, board) in all where named.isEmpty ? board.later != true : named.contains(name) {
            switch board.kind {
            case "section": try write(try section(board, scale: 4), to: folder.appendingPathComponent("\(name).png"))
            case "card": try write(try card(board), to: folder.appendingPathComponent("\(name).png"))
            default:
                for size in board.sizes ?? ["1920x1080", "1080x1350"] {
                    let parts = size.split(separator: "x").compactMap { Int($0) }
                    try draw(board, name: "\(name)-\(size)", in: Layout(width: parts[0], height: parts[1]))
                }
            }
        }
    }

    // MARK: - Readings

    private func states(_ board: Board) -> [Board.Step] {
        var held = Board.Step()
        return board.steps.map { held = $0.over(held); return held }
    }

    /// A session's id has the shape the app links to: hex digits, made from its name.
    private func id(_ name: String) -> String { String((name.utf8.map { String(format: "%02x", $0) }.joined() + "00000000").prefix(36)) }

    private func agents(_ step: Board.Step) -> Reading {
        let now = Date()
        let entries = (step.sessions ?? []).map { s -> AgentEntry in
            let state: AgentState = s.state == "needsYou" ? .needsYou : s.state == "idle" ? .idle : .working
            var entry = AgentEntry(id: id(s.name), name: s.name, state: state, subtasks: s.subtasks ?? 0)
            (entry.cwd, entry.waitingFor) = ("/sample/" + s.folder, s.waitingFor)
            entry.started = now.timeIntervalSince1970 - (s.minutes ?? 5) * 60
            return entry
        }
        let waiting = Dictionary(uniqueKeysWithValues: (step.sessions ?? []).filter { $0.state == "needsYou" }.map { s in
            (id(s.name), s.waited.map { now.timeIntervalSince1970 - $0 * 60 })
        })
        let names = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.name) })
        let board = step.turns.map { turns -> ScoreBoard in
            var tally = ScoreTally()
            for var turn in turns {
                turn.s = id(turn.s)
                tally.add(try! JSONEncoder().encode(turn))
            }
            return ScoreBoard(today: tally, older: [:], read: true, names: names, now: now, calendar: TokenScore.days)
        }
        return AgentsWidget.reading(AgentSummary(agents: AgentList.sorted(entries), busiest: nil), weekly: .notSetUp, score: board?.today.all.score,
                                    board: board, waiting: waiting, now: now)
    }

    /// Checkup's own scan and rows, over a Mac as the board describes it.
    private func checkup(_ step: Board.Step, now: Date) -> [Row] {
        var names: [String: String] = [:]
        let scan = Checkup.scan(SampleMac(processes: step.processes ?? [], now: now), names: &names, user: SampleMac.user, now: now)
        return Checkup.rows(from: nil, to: scan, home: "/sample")
    }

    /// The loads up to and including state `index`: the board's history, then one for each second of the clip so far.
    private func history(_ board: Board, _ states: [Board.Step], upTo index: Int) -> [Double] {
        let points = board.history ?? []
        var loads: [Double] = []
        let each = max(History.capacity / max(points.count - 1, 1), 1), ripple = each > 1 ? 3.0 : 0
        for i in 0..<max(points.count - 1, 0) {
            // A small ripple between the points, the same on every run.
            loads += (0..<each).map { k in max(1, points[i] + (points[i + 1] - points[i]) * Double(k) / Double(each) + ripple * sin(Double(loads.count + k) * 1.7)) }
        }
        var second = 0.0
        for state in states.prefix(index + 1) {
            while second <= (state.at ?? 0) { loads.append(state.cpu ?? 0); second += 1 }
        }
        return loads.map { $0 / 100 }
    }

    private func percent(_ value: Double) -> String { String(format: "%3.0f%%", value) }

    private func label(_ id: String, _ step: Board.Step, loads: [Double]) -> WidgetLabel {
        switch id {
        case "agents":
            let reading = agents(step)
            return WidgetLabel(icon: AgentsWidget().icon, lines: reading.lines, severity: reading.severity)
        case "cpu":
            let cpu = step.cpu ?? 0
            return WidgetLabel(icon: "cpu", lines: [Line(percent(cpu))], severity: Severity(fraction: cpu / 100),
                               look: BarLook(rawValue: step.look ?? "text") ?? .text, loads: Array(loads.suffix(24)))
        case "network":
            return WidgetLabel(icon: "network", lines: [Line(RateFormat.string(step.down ?? 0), icon: "mtats.down"),
                                                        Line(RateFormat.string(step.up ?? 0), icon: "mtats.up")], severity: .normal)
        case "gpu": return WidgetLabel(icon: "mtats.gpu", lines: [Line(percent(step.gpu ?? 0))], severity: .normal)
        default: return WidgetLabel(icon: "memorychip", lines: [Line(percent(step.ram ?? 0))], severity: .normal)
        }
    }

    private func cpuRows(_ step: Board.Step) -> [Row] {
        let cpu = step.cpu ?? 0
        // Eight cores around the total, a third of each load the system's.
        let ticks = [-6.0, -3, 2, -4, 12, 7, -2, -6].map { offset -> host_cpu_load_info in
            let busy = UInt32(min(max(cpu + offset * min(cpu / 20, 1), 0), 100) * 10)
            return host_cpu_load_info(cpu_ticks: (busy - busy / 3, busy / 3, 1000 - busy, 0))
        }
        let idle = Array(repeating: host_cpu_load_info(cpu_ticks: (0, 0, 0, 0)), count: ticks.count)
        var rows = CPUWidget.reading(previous: idle, current: ticks).rows
        // The rows of an open panel, as `CPUWidget` puts them together.
        let details = CPUDetails(thermal: .nominal, load: [2.14, 1.87, 1.62], uptime: 3 * 86400 + 4 * 3600, groups: [("Efficiency", 4), ("Performance", 4)])
        let apps = (step.apps ?? []).map { AppUse($0.name, cpu: $0.cpu) }
        rows.insert(contentsOf: details.rows(previous: idle, current: ticks) + CPUDetails.appRows(apps), at: 1)
        return rows
    }

    private func kept(_ rows: [Row], _ board: Board) -> [Row] {
        let omit = board.omit ?? []
        return rows.filter { row in !omit.contains { row.label.isEmpty ? row.value.hasPrefix($0) : row.label == $0 } }
    }

    // MARK: - The app's views

    /// The view drawn at `scale` pixels for each point.
    private func bitmap(_ view: some View, scale: CGFloat) throws -> (image: CGImage, size: CGSize) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .environment(\.colorScheme, .dark).environment(\.controlActiveState, .key))
        let window = KeyWindow(contentRect: NSRect(x: -20000, y: -20000, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.factor = scale
        window.appearance = Self.dark
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        let size = host.fittingSize
        window.setContentSize(size)
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded()), pixelsHigh: Int((size.height * scale).rounded()),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        window.orderOut(nil)
        return (try XCTUnwrap(rep.cgImage), size)
    }

    private func panel(_ board: Board, _ step: Board.Step, loads: [Double], scale: CGFloat) throws -> (image: CGImage, size: CGSize)? {
        guard let open = step.panel, !open.isEmpty else { return nil }
        let ids = board.sections ?? (board.items ?? []).reversed()
        XCTAssert(ids.contains(open), "the panel has no section \(open)")
        let selection = PanelSelection()
        selection.link = step.chosen.flatMap { AgentLink.url(id($0)) }
        selection.folded = Set(ids).subtracting([open])
        let agents = agents(step), now = Date()
        let graph = loads.suffix(History.capacity).enumerated().map { i, load in
            Sample(time: now.addingTimeInterval(Double(i - min(loads.count, History.capacity))), value: load)
        }
        func section(_ id: String) -> PanelSection {
            let (title, icon, rows, severity): (String, String?, [Row], Severity) = switch id {
            case "agents": (AgentsWidget().displayName, AgentsWidget().icon, kept(agents.rows, board), agents.severity)
            case "cpu": (CPUWidget().displayName, CPUWidget().icon, kept(cpuRows(step), board), Severity(fraction: (step.cpu ?? 0) / 100))
            case "network": (NetworkWidget().displayName, NetworkWidget().icon, [], .normal)
            case "gpu": (GPUWidget().displayName, GPUWidget().icon, [], .normal)
            case "checkup": (CheckupWidget().displayName, CheckupWidget().icon, kept(checkup(step, now: now), board), .normal)
            default: (RAMWidget().displayName, RAMWidget().icon, [], Severity(fraction: (step.ram ?? 0) / 100))
            }
            return PanelSection(title: title, icon: icon, rows: rows, graph: id == "cpu" ? graph : [], id: id, severity: severity)
        }
        let drawn = try bitmap(PanelFrame(updates: updates, checkForUpdates: {}, openSettings: {}, quit: {}, maxHeight: 1000, selection: selection) {
            ForEach(ids, id: \.self) { section($0) }
        }, scale: scale)
        XCTAssert(drawn.size.height <= 340, "the \(open) panel is \(drawn.size.height) points high: leave rows out")
        return drawn
    }

    /// The agents section alone, ending below the last session.
    private func section(_ board: Board, scale: CGFloat) throws -> CGImage {
        let step = try XCTUnwrap(states(board).last)
        let reading = agents(step)
        let rows = Array(reading.rows.prefix(through: reading.rows.lastIndex { $0.link != nil } ?? 0))
        return try bitmap(VStack(spacing: 0) {
            PanelSection(title: AgentsWidget().displayName, icon: AgentsWidget().icon, rows: rows, id: "agents", severity: reading.severity)
        }.padding(.top, -1).clipped().frame(width: Grid.width).monospacedDigit().environment(PanelSelection()), scale: scale).image
    }

    // MARK: - Pictures

    /// A picture whose y grows downwards, drawn as the dark menu bar draws.
    private func canvas(_ width: Int, _ height: Int, _ body: (CGContext) -> Void) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        Self.dark.performAsCurrentDrawingAppearance { body(context) }
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(context.makeImage())
    }

    private func data(_ image: CGImage) throws -> Data {
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    private func write(_ image: CGImage, to url: URL) throws { try data(image).write(to: url) }

    private func place(_ image: CGImage, _ rect: CGRect) {
        NSImage(cgImage: image, size: rect.size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func fill(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 0, border: NSColor? = nil, width: CGFloat = 1) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.setFill()
        path.fill()
        if let border { border.setStroke(); path.lineWidth = width; path.stroke() }
    }

    /// Words centred on the height of `rect`, at its left edge or in its middle.
    private func words(_ text: String, in rect: CGRect, size: CGFloat, weight: NSFont.Weight = .semibold, color: NSColor = cream,
                       centred: Bool = false, mono: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.alignment = centred ? .center : .left
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let height = string.boundingRect(with: rect.size, options: .usesLineFragmentOrigin).height
        XCTAssert(height <= rect.height + 1, "no room for: \(text)")
        string.draw(with: CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height), options: .usesLineFragmentOrigin)
    }

    private func itemRect(_ index: Int, _ scene: Scene, _ layout: Layout) -> CGRect {
        let gap: CGFloat = 14, margin: CGFloat = 2
        let after = scene.widths[(index + 1)...].reduce(0) { $0 + $1 + 2 * margin + gap }
        let width = scene.widths[index] + 2 * margin
        return CGRect(x: layout.itemsEnd - (after + width + gap / 2) * layout.scale, y: 0, width: width * layout.scale, height: layout.barHeight)
    }

    private func picture(_ board: Board, _ scene: Scene, _ layout: Layout) throws -> CGImage {
        let items = board.items ?? [], step = scene.step, s = layout.scale
        return try canvas(layout.width, layout.height) { context in
            fill(CGRect(x: 0, y: 0, width: layout.width, height: layout.height), Self.ink)
            fill(CGRect(x: 0, y: 0, width: CGFloat(layout.width), height: layout.barHeight), NSColor(white: 0.17, alpha: 1))
            for (index, id) in items.enumerated() {
                let rect = itemRect(index, scene, layout), label = scene.labels[index]
                // Checkup has no item: it opens with CPU's.
                if (step.panel == "checkup" ? "cpu" : step.panel) == id { fill(rect.insetBy(dx: -3 * s, dy: 2 * s), NSColor(white: 1, alpha: 0.18), radius: 5 * s) }
                context.saveGState()
                context.scaleBy(x: s, y: s)
                label.draw(at: CGPoint(x: rect.minX / s + (rect.width / s - label.size.width) / 2, y: (24 - label.size.height) / 2), scale: s)
                context.restoreGState()
            }
            let showsTab = step.showsTab == true
            if showsTab, var tab = board.tab { tab.lines = step.tabLines ?? tab.lines; draw(tab, layout) }
            else if let panel = scene.panel {
                let rect = CGRect(origin: layout.panelOrigin, size: CGSize(width: panel.width, height: panel.height))
                place(panel, rect)
                fill(rect, .clear, radius: 10 * s, border: NSColor(white: 1, alpha: 0.2), width: 2)
            }
            // Every caption of a board takes as many lines as its longest, so that a second line does not move the first.
            let lines = { (text: String) in text.components(separatedBy: "\n").count }
            let said = step.caption ?? ""
            let most = board.steps.compactMap(\.caption).map(lines).max() ?? 1
            let caption = said + String(repeating: "\n ", count: max(most - lines(said), 0))
            if layout.tall {
                words(caption, in: CGRect(x: 60, y: CGFloat(layout.height) - 220, width: CGFloat(layout.width) - 120, height: 190), size: 48, centred: true)
            } else {
                // Beside the panel, level with its middle, so that the two read as one picture.
                let left: CGFloat = showsTab ? 90 : 110
                let room = (showsTab ? layout.tabRect.minX - 160 : layout.panelOrigin.x - left - 40)
                words(caption, in: CGRect(x: left, y: 310, width: room, height: 480), size: showsTab ? 54 : 70)
            }
        }
    }

    /// A terminal as a plain box that looks like no product.
    private func draw(_ tab: Board.Tab, _ layout: Layout) {
        let box = layout.tabRect, s = layout.tabScale
        fill(box, NSColor(white: 0.07, alpha: 1), radius: 8 * s, border: NSColor(white: 1, alpha: 0.25), width: 2)
        let width = box.width / CGFloat(max(tab.names.count, 1))
        for (index, name) in tab.names.enumerated() {
            let rect = CGRect(x: box.minX + CGFloat(index) * width, y: box.minY, width: width, height: 34 * s).insetBy(dx: 4 * s, dy: 5 * s)
            if name == tab.front { fill(rect, NSColor(white: 0.24, alpha: 1), radius: 5 * s) }
            words(name, in: rect, size: 13 * s, color: name == tab.front ? Self.cream : NSColor(white: 0.55, alpha: 1), centred: true)
        }
        for (index, line) in tab.lines.enumerated() {
            let cursor = index == tab.lines.count - 1 ? " \u{2588}" : ""
            words(line + cursor, in: CGRect(x: box.minX + 16 * s, y: box.minY + (52 + CGFloat(index) * 38) * s, width: box.width - 24 * s, height: 24 * s),
                  size: 13 * s, weight: .regular, mono: true)
        }
    }

    private func endPicture(_ end: Board.End, _ layout: Layout) throws -> CGImage {
        let icon = try XCTUnwrap(NSImage(contentsOf: Self.root.appendingPathComponent("Resources/AppIcon.icns")))
        let width = CGFloat(layout.width), middle = CGFloat(layout.height) / 2
        return try canvas(layout.width, layout.height) { _ in
            fill(CGRect(x: 0, y: 0, width: layout.width, height: layout.height), Self.ink)
            icon.draw(in: CGRect(x: width / 2 - 130, y: middle - 280, width: 260, height: 260), from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: nil)
            words(end.title, in: CGRect(x: 60, y: middle + 10, width: width - 120, height: 100), size: 76, weight: .bold, centred: true)
            words(end.line, in: CGRect(x: 60, y: middle + 130, width: width - 120, height: 100), size: 34, weight: .regular,
                  color: NSColor(white: 0.7, alpha: 1), centred: true)
        }
    }

    private func drawPointer(at point: CGPoint, scale s: CGFloat) {
        let path = NSBezierPath()
        let corners = [(0.0, 0.0), (0, 16), (3.8, 12.4), (6.4, 18.4), (9, 17.3), (6.4, 11.4), (11.6, 11.4)]
        for (index, corner) in corners.enumerated() {
            let at = CGPoint(x: point.x + corner.0 * s, y: point.y + corner.1 * s)
            if index == 0 { path.move(to: at) } else { path.line(to: at) }
        }
        path.close()
        NSColor.black.setFill()
        path.fill()
        NSColor.white.setStroke()
        path.lineWidth = s
        path.stroke()
    }

    // MARK: - Boards

    /// A still draws the last state; a clip draws thirty frames a second into a folder of its own.
    private func draw(_ board: Board, name: String, in layout: Layout) throws {
        let all = states(board), items = board.items ?? []
        var widest: [CGFloat] = [], look: String?
        var scenes: [Scene] = []
        for (index, step) in all.enumerated() {
            var scene = Scene(step: step)
            let loads = history(board, all, upTo: index)
            scene.labels = items.map { label($0, step, loads: loads) }
            // The app's rule: a label never gets narrower, until a change of looks makes the items anew.
            if widest.isEmpty || look != step.look { (widest, look) = (items.map { _ in 0 }, step.look) }
            widest = zip(widest, scene.labels).map { max($0, $1.size.width.rounded(.up)) }
            scene.widths = widest
            if board.kind == "clip" || index == all.count - 1, let drawn = try panel(board, step, loads: loads, scale: layout.scale) {
                scene.panel = drawn.image
            }
            scenes.append(scene)
        }
        guard board.kind == "clip" else {
            return try write(try picture(board, try XCTUnwrap(scenes.last), layout), to: folder.appendingPathComponent("\(name).png"))
        }

        // Where the pointer is to be, and by when.
        var path: [(at: Double, point: CGPoint?, move: Double)] = []
        for scene in scenes {
            guard let cursor = scene.step.cursor else { continue }
            var point: CGPoint?
            if let id = cursor.item, let index = items.firstIndex(of: id) {
                let rect = itemRect(index, scene, layout)
                point = CGPoint(x: rect.midX, y: rect.midY)
            } else if let p = cursor.panel {
                point = CGPoint(x: layout.panelOrigin.x + p[0] * layout.scale, y: layout.panelOrigin.y + p[1] * layout.scale)
            } else if let p = cursor.tab {
                point = CGPoint(x: layout.tabRect.minX + p[0] * layout.tabScale, y: layout.tabRect.minY + p[1] * layout.tabScale)
            } else if let p = cursor.frame {
                // In parts of the frame, so that one place serves both sizes.
                point = CGPoint(x: p[0] * Double(layout.width), y: p[1] * Double(layout.height))
            }
            path.append((scene.step.at ?? 0, cursor.hidden == true ? nil : point, cursor.move ?? 0.6))
        }
        func pointer(_ t: Double) -> CGPoint? {
            var from: CGPoint?
            for key in path {
                if t >= key.at { from = key.point; continue }
                guard let a = from, let b = key.point, t > key.at - key.move else { break }
                let x = (t - (key.at - key.move)) / key.move, eased = x * x * (3 - 2 * x)
                return CGPoint(x: (a.x + (b.x - a.x) * eased).rounded(), y: (a.y + (b.y - a.y) * eased).rounded())
            }
            return from
        }

        let frames = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        let bases = try scenes.map { try picture(board, $0, layout) }
        let end = try board.end.map { try endPicture($0, layout) }
        var held: (key: String, data: Data) = ("", Data())
        for frame in 0..<Int((try XCTUnwrap(board.seconds) * Self.fps).rounded()) {
            let t = Double(frame) / Self.fps
            let state = max((all.lastIndex { ($0.at ?? 0) <= t + 1e-6 }) ?? 0, 0)
            let ended = board.end.map { t >= $0.at - 1e-6 } ?? false
            let point = ended ? nil : pointer(t)
            let key = ended ? "end" : "\(state) \(point.map { "\($0.x) \($0.y)" } ?? "")"
            if key != held.key {
                var image = ended ? try XCTUnwrap(end) : bases[state]
                if let point {
                    let base = image
                    image = try canvas(layout.width, layout.height) { _ in
                        place(base, CGRect(x: 0, y: 0, width: layout.width, height: layout.height))
                        drawPointer(at: point, scale: layout.scale)
                    }
                }
                held = (key, try data(image))
            }
            try held.data.write(to: frames.appendingPathComponent(String(format: "%04d.png", frame)))
        }
    }

    /// The link card: the site's card with its words changed and the agents section beside them. The trace below stays.
    private func card(_ board: Board) throws -> CGImage {
        let old = try XCTUnwrap(NSImage(contentsOf: Self.root.appendingPathComponent("site/public/og.png")))
        let panel = try section(board, scale: 1.5)
        let headline = try XCTUnwrap(board.headline)
        return try canvas(1200, 630) { _ in
            old.draw(in: CGRect(x: 0, y: 0, width: 1200, height: 630), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            fill(CGRect(x: 0, y: 0, width: 1200, height: 364), Self.cream)
            let grid = NSColor(srgbRed: 0xE6 / 255, green: 0xDC / 255, blue: 0xC4 / 255, alpha: 1)
            for x in stride(from: 48, to: 1200, by: 48) { fill(CGRect(x: x, y: 0, width: 1, height: 364), grid) }
            for y in stride(from: 48, to: 364, by: 48) { fill(CGRect(x: 0, y: y, width: 1200, height: 1), grid) }
            func text(_ string: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight, kern: CGFloat = 0) {
                NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight, width: .expanded),
                                                                .foregroundColor: Self.ink, .kern: kern]).draw(at: point)
            }
            text("mtats", at: CGPoint(x: 72, y: 50), size: 128, weight: .heavy, kern: -3)
            text(headline, at: CGPoint(x: 80, y: 220), size: 50, weight: .semibold)
            let size = CGSize(width: panel.width, height: panel.height)
            let rect = CGRect(x: 1152 - size.width, y: max((364 - size.height) / 2, 14), width: size.width, height: size.height)
            XCTAssert(rect.maxY <= 364, "the card's panel is \(size.height) high")
            place(panel, rect)
            fill(rect, .clear, radius: 15, border: Self.ink, width: 3)
        }
    }
}
