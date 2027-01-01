// SPDX-License-Identifier: MIT
// The waits a user sees, timed from outside the app. Used by probe-app.sh, which keeps its lines as facts.
//   times <mtats.app> <its executable> [<app argument>...]
// Starts the app with `open` and prints, each in whole milliseconds:
//   time launch_items_ms          process start (the kernel's) until accessibility lists a status item of the app
//   time panel_open_ms            left button down on the CPU item until the panel's window is on screen and
//                                 accessibility reads the CPU's first core in it
// The first CPU figure is not timed: accessibility gives a status item no text on any macOS (see compare_look.py), so
// what a label reads cannot be asked from outside the app.
// A wait it cannot see is a line "untimed <name> <why>". Each is read by polling, every 10 ms plus what the question
// takes, so it is late by that much and never early. It does not quit the app.
import AppKit
import ApplicationServices

setbuf(stdout, nil) // a run that is cut off keeps the lines it had

let limit = 30.0 // seconds for any one wait
var base = mach_timebase_info_data_t()
mach_timebase_info(&base)
func milliseconds(since start: UInt64) -> Int { Int((mach_absolute_time() - start) * UInt64(base.numer) / UInt64(base.denom) / 1_000_000) }

func untimed(_ names: [String], _ why: String) -> Never {
    for name in names { print("untimed \(name) \(why)") }
    exit(0)
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

/// The first element that `matches`, the element itself counted.
func find(_ element: AXUIElement, depth: Int = 0, _ matches: (AXUIElement) -> Bool) -> AXUIElement? {
    if matches(element) { return element }
    guard depth < 12, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
    for child in children { if let found = find(child, depth: depth + 1, matches) { return found } }
    return nil
}

func process(running executable: String) -> pid_t? {
    var pids = [pid_t](repeating: 0, count: 8192)
    let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    var path = [CChar](repeating: 0, count: 4096)
    return pids.prefix(max(Int(count), 0)).first { proc_pidpath($0, &path, UInt32(path.count)) > 0 && String(cString: path) == executable }
}

/// When the kernel started the process, in the units of mach_absolute_time.
func started(_ pid: pid_t) -> UInt64? {
    var usage = rusage_info_v0()
    let result = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V0, $0) }
    }
    return result == 0 ? usage.ri_proc_start_abstime : nil
}

/// Whether a panel of the app is on screen and `matches` an element in it.
func panelShown(_ pid: pid_t, _ app: AXUIElement, _ matches: (AXUIElement) -> Bool = { _ in true }) -> Bool {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.contains { info in
        guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
              let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
              bounds.width > 80, bounds.height > 60, (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0 > 0 else { return false }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(bounds.midX), Float(bounds.midY), &hit) == .success, var top = hit else { return false }
        while let role = attribute(top, kAXRoleAttribute) as? String, role != "AXPopover", role != kAXWindowRole,
              let parent = attribute(top, kAXParentAttribute) { top = parent as! AXUIElement }
        // A walk that ran out of parents is not a panel, and the menu bar below it has text of its own.
        guard ["AXPopover", kAXWindowRole].contains(attribute(top, kAXRoleAttribute) as? String ?? "") else { return false }
        return find(top, matches) != nil
    }
}

var args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else {
    FileHandle.standardError.write(Data("usage: times <mtats.app> <its executable> [<app argument>...]\n".utf8))
    exit(64)
}
let (bundle, named) = (args.removeFirst(), args.removeFirst())
// proc_pidpath answers with the real path.
let executable = realpath(named, nil).map { String(cString: $0) } ?? named
print("untimed first_cpu_figure_ms accessibility gives a status item no text")
let all = ["launch_items_ms", "panel_open_ms"]
guard AXIsProcessTrusted() else { untimed(all, "accessibility is not granted on this machine") }
guard process(running: executable) == nil else { untimed(all, "a copy was already running") }

let open = Process()
open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
open.arguments = ["-n", bundle, "--args"] + args
let asked = mach_absolute_time()
guard (try? open.run()) != nil else { untimed(all, "open could not be run") }
var found: pid_t?
while found == nil, Double(milliseconds(since: asked)) < limit * 1000 {
    found = process(running: executable)
    if found == nil { usleep(5_000) }
}
guard let pid = found, let start = started(pid) else { untimed(all, "the app's process was not seen") }

let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 1)
var items: [AXUIElement] = []
while items.isEmpty, Double(milliseconds(since: start)) < limit * 1000 {
    var bar: CFTypeRef?
    if AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar) == .success {
        items = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    if items.isEmpty { usleep(10_000) }
}
guard !items.isEmpty else { untimed(all, "no status item within \(Int(limit)) s") }
print("time launch_items_ms \(milliseconds(since: start))")

sleep(5) // the start's own work is over, and the CPU has two samples to compare at either speed
guard CGPreflightPostEventAccess() else { untimed(["panel_open_ms"], "posting a click is not granted on this machine") }
// The items are listed in the order they were made, the CPU's second. Nothing names them, so the panel has to show that
// it is the CPU's, or the wait stays untimed.
guard items.count > 1, let value = attribute(items[1], "AXFrame"), CFGetTypeID(value) == AXValueGetTypeID() else { untimed(["panel_open_ms"], "no second item to click") }
var frame = CGRect.zero
AXValueGetValue(value as! AXValue, .cgRect, &frame)
let point = CGPoint(x: frame.midX, y: frame.midY)
guard CGDisplayBounds(CGMainDisplayID()).contains(point) else { untimed(["panel_open_ms"], "the CPU item is not on the screen") }
guard !panelShown(pid, app) else { untimed(["panel_open_ms"], "a panel was open before the click") }
let source = CGEventSource(stateID: .hidSystemState)
func post(_ type: CGEventType) {
    let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
    if type != .mouseMoved { event?.setIntegerValueField(.mouseEventClickState, value: 1) }
    event?.post(tap: .cghidEventTap)
}
post(.mouseMoved)
usleep(300_000)
let pressed = mach_absolute_time()
post(.leftMouseDown)
var shown: Int?, released = false
while shown == nil, milliseconds(since: pressed) < 5_000 {
    if !released, milliseconds(since: pressed) >= 80 { post(.leftMouseUp); released = true }
    if panelShown(pid, app, { attribute($0, kAXDescriptionAttribute) as? String == "Core 1" }) { shown = milliseconds(since: pressed) } else { usleep(10_000) }
}
if !released { usleep(80_000); post(.leftMouseUp) }
if let shown { print("time panel_open_ms \(shown)") } else { print("untimed panel_open_ms no panel showing the CPU's cores within 5 s of the click") }
