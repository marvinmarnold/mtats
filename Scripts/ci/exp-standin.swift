// SPDX-License-Identifier: MIT
// Throwaway experiment: a stand-in for mtats' status items. Never merged. Arguments: <log file> <mode>.
//   mode press-down      one item acting at the press, a transient popover at each opening, the global monitor
//   mode press-fallback  the same with the popover's behaviour .applicationDefined
//   mode press-up        control: the item acts at the release
//   mode script          no items; SIGUSR1 runs the lines of <log file>.cmd: make|hide|show|spaced <names>, keys <label>,
//                        save (remember the saved places), restore (write them back 0.3 s later)
//                        Also: keep (first line: this turn is one change, its places are kept in one pending set and
//                        written back 0.3 s later), then <seconds> (the rest runs that much later), give <a> <b>
//                        (a gets the saved place of b), quit
//                        And: layout compact|separate, by the way of Info.plist "Variant": A hide and show in one
//                        turn, B hide, 0.3 s, places, show, C remove, 0.3 s, places, make anew,
//                        D as B, but the items are made before the 0.3 s
//   mode places          five items; SIGUSR1 hides the middle one for 2 s. Info.plist "Variant": none | now | later
import AppKit

let logFile = CommandLine.arguments[1]
let mode = CommandLine.arguments[2]
FileManager.default.createFile(atPath: logFile, contents: nil)
let handle = FileHandle(forWritingAtPath: logFile)!
func now() -> Double { ProcessInfo.processInfo.systemUptime }
func log(_ text: String) { handle.write(Data(String(format: "%.4f %@\n", now(), text).utf8)) }

final class D: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    var items: [NSStatusItem] = []
    var popover: NSPopover?
    var closing: [NSPopover] = [] // held until popoverDidClose
    var isOpen = false
    var closedAt: Double?
    var monitor: Any?
    var sources: [DispatchSourceSignal] = []
    var held = false
    var named: [String: NSStatusItem] = [:]
    var places: [String: Any] = [:]
    var pending: [String: Any] = [:] // read and not yet written back
    var pendingTimer: Timer?
    let variant = Bundle.main.object(forInfoDictionaryKey: "Variant") as? String ?? "none"

    func applicationDidFinishLaunching(_ n: Notification) {
        log("start mode=\(mode) variant=\(variant) reduceMotion=\(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)")
        for name in mode == "script" ? [] : mode == "places" ? ["A", "B", "C", "D", "E"] : ["PRESS"] {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = name
            item.isVisible = true
            item.button?.title = name
            items.append(item)
        }
        if mode.hasPrefix("press") { setUpPress() }
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [unowned self] in mode == "places" ? hideAndShow() : mode == "script" ? run() : state() }
        source.resume()
        sources.append(source)
        if !mode.hasPrefix("press") { keys("at launch"); after(1) { [unowned self] in keys("started") } }
    }

    func after(_ seconds: Double, _ work: @escaping () -> Void) {
        RunLoop.main.add(Timer(timeInterval: seconds, repeats: false) { _ in work() }, forMode: .common)
    }

    // MARK: the press

    func setUpPress() {
        let button = items[0].button!
        button.target = self
        button.action = #selector(press)
        if mode != "press-up" { button.sendAction(on: .leftMouseDown) }
        // The button's state as this app sees it, so that the length of a posted press is measured here too.
        let timer = Timer(timeInterval: 0.005, repeats: true) { [unowned self] _ in
            let down = NSEvent.pressedMouseButtons & 1 != 0
            if down != held { held = down; log("button \(down ? "down" : "up")") }
        }
        RunLoop.main.add(timer, forMode: .common)
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            log(String(format: "local %@ eventAt=%.4f", event.type == .leftMouseDown ? "down" : "up", event.timestamp))
            return event
        }
        log("ready")
    }

    @objc func press() {
        let event = NSApp.currentEvent
        log(String(format: "action isOpen=%d type=%d eventAt=%.4f sinceClose=%.4f", isOpen ? 1 : 0, Int(event?.type.rawValue ?? 0),
                   event?.timestamp ?? 0, closedAt.map { now() - $0 } ?? -1))
        if isOpen {
            log("answer close")
            popover?.performClose(nil)
        } else if let closed = closedAt, now() - closed < 0.25 {
            log("answer nothing")
        } else {
            log("answer open")
            open()
        }
    }

    func open() {
        let next = NSPopover()
        next.behavior = mode == "press-fallback" ? .applicationDefined : .transient
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 180))
        let label = NSTextField(labelWithString: "stand-in panel")
        label.frame = NSRect(x: 20, y: 80, width: 200, height: 20)
        content.view.addSubview(label)
        next.contentViewController = content
        next.delegate = self
        popover = next
        isOpen = true
        let button = items[0].button!
        next.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        log("shown isShown=\(next.isShown)")
        if monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [unowned self] event in
                log(String(format: "monitor eventAt=%.4f isOpen=%d", event.timestamp, isOpen ? 1 : 0))
                if isOpen { popover?.performClose(nil) }
            }
        }
    }

    func popoverWillClose(_ notification: Notification) {
        log("willClose")
        guard let which = notification.object as? NSPopover else { return }
        closing.append(which)
        if which === popover { isOpen = false; closedAt = now(); popover = nil }
    }

    func popoverDidClose(_ notification: Notification) {
        log("didClose")
        closing.removeAll { $0 === notification.object as? NSPopover }
        if !isOpen, closing.isEmpty, let held = monitor { NSEvent.removeMonitor(held); monitor = nil }
    }

    func state() { log("state isOpen=\(isOpen ? 1 : 0) shown=\(popover?.isShown == true ? 1 : 0)") }

    // MARK: the places

    func saved() -> [String: Any] {
        UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?.filter { $0.key.hasPrefix("NSStatusItem") } ?? [:]
    }

    func keys(_ step: String) {
        log("keys \(step): " + saved().sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " | "))
    }

    /// The design's `keepingPlaces`: read the places, change, write them back (not at all, at once, or 0.3 s later).
    func keepingPlaces(_ step: String, _ change: () -> Void) {
        let places = saved().filter { $0.key.hasPrefix("NSStatusItem Preferred Position ") }
        change()
        keys("\(step), changed")
        let back = { places.forEach { UserDefaults.standard.set($0.value, forKey: $0.key) } }
        switch variant {
        case "now": back(); keys("\(step), put back")
        case "later": after(0.3) { [unowned self] in back(); keys("\(step), put back") }
        default: break
        }
    }

    func hideAndShow() {
        keepingPlaces("hide") { items[2].isVisible = false }
        after(2) { [unowned self] in
            keepingPlaces("show") { items[2].isVisible = true }
            after(1) { [unowned self] in keys("shown for 1 s") }
        }
    }

    // MARK: the script

    func run() {
        let text = (try? String(contentsOfFile: logFile + ".cmd", encoding: .utf8)) ?? ""
        turn(text.split(separator: "\n").map(String.init))
    }

    /// The design's `keepingPlaces` with its one pending set and one timer.
    func keeping(_ change: () -> Void) {
        let read = saved().filter { $0.key.hasPrefix("NSStatusItem Preferred Position ") }
        pending.merge(read) { held, _ in held }
        change()
        keys("changed, \(pending.count) pending")
        pendingTimer?.invalidate()
        let timer = Timer(timeInterval: 0.3, repeats: false) { [unowned self] _ in
            pending.forEach { UserDefaults.standard.set($0.value, forKey: $0.key) }
            pending = [:]
            keys("pending written")
        }
        RunLoop.main.add(timer, forMode: .common)
        pendingTimer = timer
    }

    func turn(_ lines: [String]) {
        if lines.first == "keep" { keeping { each(Array(lines.dropFirst())) } } else { each(lines) }
    }

    func each(_ lines: [String]) {
        for (at, line) in lines.enumerated() {
            var words = line.split(separator: " ").map(String.init)
            let verb = words.removeFirst()
            log("command \(line)")
            switch verb {
            case "make":
                for name in words { make(name) }
            case "hide", "show":
                for name in words { named[name]?.isVisible = verb == "show" }
                keys("after \(line)")
            case "spaced":
                for (index, name) in words.enumerated() {
                    after(0.3 * Double(index)) { [unowned self] in named[name]?.isVisible = true; keys("spaced show \(name)") }
                }
            case "save":
                places = saved().filter { $0.key.hasPrefix("NSStatusItem Preferred Position ") }
                keys("saved \(places.count) places")
            case "restore":
                after(0.3) { [unowned self] in
                    places.forEach { UserDefaults.standard.set($0.value, forKey: $0.key) }
                    keys("restored")
                }
            case "then":
                let rest = Array(lines.dropFirst(at + 1))
                after(Double(words[0]) ?? 0) { [unowned self] in turn(rest) }
                return
            case "give":
                let from = "NSStatusItem Preferred Position \(words[1])"
                UserDefaults.standard.set(saved()[from], forKey: "NSStatusItem Preferred Position \(words[0])")
                keys("gave \(words[0]) the place of \(words[1])")
            case "quit": NSApp.terminate(nil)
            case "layout": layout(compact: words[0] == "compact")
            default: keys(words.joined(separator: " "))
            }
        }
    }

    @discardableResult func make(_ name: String) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        keys("made \(name), not named")
        item.autosaveName = name
        item.button?.title = name
        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        items.append(item)
        named[name] = item
        keys("named \(name), isVisible=\(item.isVisible)")
        return item
    }

    @objc func clicked(_ sender: NSStatusBarButton) { log("clicked \(sender.title)") }

    // MARK: the three ways to change the layout

    func layout(compact: Bool) {
        let wanted = compact ? ["Z"] : ["A", "B", "C", "D", "E"]
        let show = { [unowned self] in
            // The sketch's line: a compact item with no saved place takes that of the rightmost widget item.
            let key = "NSStatusItem Preferred Position "
            if compact, variant.hasPrefix("C"), named["Z"] == nil {
                if saved()[key + "Z"] == nil, let right = ["A", "B", "C", "D", "E"].compactMap({ saved()[key + $0] as? Double }).min() {
                    UserDefaults.standard.set(right, forKey: key + "Z")
                }
                if variant == "Cdrop" { for k in ["Visible", "VisibleCC"] { UserDefaults.standard.removeObject(forKey: "NSStatusItem \(k) Z") } }
                keys("before making Z")
            }
            for name in wanted { (named[name] ?? make(name)).isVisible = true }
            log("shown \(wanted.joined())")
            keys("shown")
        }
        let hideOthers = { [unowned self] (all: Bool) in
            log("gone")
            for (name, item) in named where all || !wanted.contains(name) { item.isVisible = false }
        }
        if variant == "A" {
            keeping { hideOthers(false); show() }
            return
        }
        pending.merge(saved().filter { $0.key.hasPrefix("NSStatusItem Preferred Position ") }) { held, _ in held }
        if variant == "B" || variant == "D" {
            hideOthers(true)
            // D: making an item whose stored visibility is hidden deletes its saved place, so make before the write.
            if variant == "D" { for name in wanted where named[name] == nil { make(name) } }
        } else {
            log("gone")
            for (name, item) in named where name != "M" && name != "N" { // M, N stand for other apps' items
                NSStatusBar.system.removeStatusItem(item)
                items.removeAll { $0 === item }
                named[name] = nil
            }
        }
        keys("off the bar, \(pending.count) pending")
        pendingTimer?.invalidate()
        let timer = Timer(timeInterval: 0.3, repeats: false) { [unowned self] _ in
            pending.forEach { UserDefaults.standard.set($0.value, forKey: $0.key) }
            pending = [:]
            show()
        }
        RunLoop.main.add(timer, forMode: .common)
        pendingTimer = timer
    }

    // The quit of 0.2.0: items off the bar, 0.3 s, every "NSStatusItem " key back, then exit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        keys("quit, before")
        var places = saved().filter { $0.key.hasPrefix("NSStatusItem ") }
        places.merge(pending) { _, held in held }
        pendingTimer?.invalidate()
        popover?.performClose(nil)
        items.forEach(NSStatusBar.system.removeStatusItem)
        items = []
        after(0.3) { [unowned self] in
            places.forEach { UserDefaults.standard.set($0.value, forKey: $0.key) }
            keys("quit, put back")
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

let delegate = D()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
