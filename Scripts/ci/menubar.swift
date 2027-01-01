// SPDX-License-Identifier: MIT
// Looks at the menu bar from outside the app and clicks it. Used by look.sh; prints JSON.
//   menubar system            displays, notch, Reduce Motion as any app reads it, and what this process is allowed to do
//   menubar windows           every window the window server knows, front to back
//   menubar onscreen          the windows on screen alone, whose order is the order front to back
//   menubar items <pid>       the app's status items and its open windows and panels, through accessibility
//   menubar click <x> <y> <pid> [<ms> [<x0> <y0>]]   one left click (points, origin top left), the button held 80 ms or
//                             <ms>, then what the app's panels did until 1.5 s after the release. With x0 y0, a click
//                             there first and the measured one 0.3 s after its release: a press while a panel fades.
//   menubar key <code>        one key down and up (53 is Escape)
//   menubar press <pid> <n>   the accessibility press on the app's n-th status item (from 0), as VoiceOver does it
//   menubar choose <pid> <title>   picks an entry of the pop-up button in the app's open windows (the layout picker)
//   menubar widen             puts the first display in its mode nearest 1920 points wide, for this login: a runner's
//                             1024 has no room for every item, and macOS leaves out what does not fit
//   menubar quit <pid>        asks the app to quit, as the Dock would
//   menubar front             pid and identifier of the front app
//   menubar text <pid>        the value of the app's first text area
//   menubar fullscreen <pid> <0|1>   sets AXFullScreen of the app's first window
//   menubar move <x> <y>      the mouse moved there, no click
// It never asks for a permission: what is not already granted is reported and left out.
import AppKit
import ApplicationServices

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("menubar: \(message)\n".utf8))
    exit(1)
}

func printJSON(_ value: Any) {
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { fail("not JSON") }
    print(String(decoding: data, as: UTF8.self))
}

func box(_ rect: CGRect) -> [String: Double] {
    ["x": rect.minX, "y": rect.minY, "w": rect.width, "h": rect.height]
}

func system() {
    let screens = NSScreen.screens.map { screen -> [String: Any] in
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return ["frame": box(CGDisplayBounds(id)), "scale": screen.backingScaleFactor,
                "builtIn": CGDisplayIsBuiltin(id) != 0, "asleep": CGDisplayIsAsleep(id) != 0,
                "notch": screen.safeAreaInsets.top > 0,
                "menuBarHeight": screen.frame.maxY - screen.visibleFrame.maxY]
    }
    printJSON(["screens": screens, "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
               "screenCapture": CGPreflightScreenCaptureAccess(),
               "postEvents": CGPreflightPostEventAccess(), "accessibility": AXIsProcessTrusted()])
}

func windows(_ option: CGWindowListOption = .optionAll) {
    let list = CGWindowListCopyWindowInfo([option], kCGNullWindowID) as? [[String: Any]] ?? []
    printJSON(list.map { info -> [String: Any] in
        let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
        return ["id": info[kCGWindowNumber as String] ?? 0, "pid": info[kCGWindowOwnerPID as String] ?? 0,
                "owner": info[kCGWindowOwnerName as String] ?? "", "name": info[kCGWindowName as String] ?? "",
                "layer": info[kCGWindowLayer as String] ?? 0, "alpha": info[kCGWindowAlpha as String] ?? 0,
                "onScreen": info[kCGWindowIsOnscreen as String] ?? false, "frame": box(bounds)]
    })
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let value = attribute(element, "AXFrame"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var rect = CGRect.zero
    return AXValueGetValue(value as! AXValue, .cgRect, &rect) ? rect : nil
}

/// One element with the attributes that say what it is, and everything below it.
func tree(_ element: AXUIElement, depth: Int = 0) -> [String: Any] {
    var node: [String: Any] = [:]
    for (key, name) in [("role", kAXRoleAttribute), ("title", kAXTitleAttribute), ("value", kAXValueAttribute),
                        ("description", kAXDescriptionAttribute), ("identifier", kAXIdentifierAttribute)] {
        if let text = attribute(element, name) as? String, !text.isEmpty { node[key] = text }
    }
    if ["AXCheckBox", "AXRadioButton"].contains(node["role"] as? String), let state = attribute(element, kAXValueAttribute) as? NSNumber {
        node["state"] = state.intValue
    }
    if attribute(element, kAXEnabledAttribute) as? Bool == false { node["enabled"] = false }
    if let rect = frame(element) { node["frame"] = box(rect) }
    if depth < 12, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement], !children.isEmpty {
        node["children"] = children.map { tree($0, depth: depth + 1) }
    }
    return node
}

/// The app's windows below the menu bar that are on screen now: panels and Settings, front to back.
func openWindows(_ pid: pid_t) -> [(id: Int, frame: CGRect, alpha: Double)] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { info in
        guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
              let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
              bounds.width > 80, bounds.height > 60 else { return nil }
        return ((info[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0, bounds,
                (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0)
    }
}

/// A popover hangs from no attribute of the app, so ask what is at its middle and climb to the top of that.
func panel(_ app: AXUIElement, at rect: CGRect) -> [String: Any]? {
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(app, Float(rect.midX), Float(rect.midY), &hit) == .success, var top = hit else { return nil }
    while let role = attribute(top, kAXRoleAttribute) as? String, role != "AXPopover", role != kAXWindowRole,
          let parent = attribute(top, kAXParentAttribute) { top = parent as! AXUIElement }
    return tree(top)
}

/// The app's status items, as accessibility elements.
func extras(_ app: AXUIElement) -> (error: AXError, items: [AXUIElement]) {
    var bar: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar)
    return (error, error == .success ? attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? [] : [])
}

func press(_ pid: pid_t, _ index: Int) {
    guard AXIsProcessTrusted() else { fail("accessibility is not granted to this process") }
    let found = extras(AXUIElementCreateApplication(pid)).items
    guard found.indices.contains(index) else { fail("no item \(index): the app has \(found.count)") }
    let error = AXUIElementPerformAction(found[index], kAXPressAction as CFString)
    guard error == .success else { fail("the press was refused: \(error.rawValue)") }
}

/// The first element of a role below `element`, the element itself counted.
func find(_ element: AXUIElement, role: String, depth: Int = 0) -> AXUIElement? {
    if attribute(element, kAXRoleAttribute) as? String == role { return element }
    guard depth < 12, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
    return children.lazy.compactMap { find($0, role: role, depth: depth + 1) }.first
}

func all(_ element: AXUIElement, role: String, depth: Int = 0) -> [AXUIElement] {
    if attribute(element, kAXRoleAttribute) as? String == role { return [element] }
    guard depth < 12 else { return [] }
    return (attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap { all($0, role: role, depth: depth + 1) }
}

func choose(_ pid: pid_t, _ title: String) {
    guard AXIsProcessTrusted() else { fail("accessibility is not granted to this process") }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
    // Settings has a pop-up button for each look too: the layout's is the one that shows a layout.
    let layouts = ["Automatic", "One item for each", "One item for all"]
    let buttons = windows.flatMap { all($0, role: kAXPopUpButtonRole) }
    guard let button = buttons.first(where: { layouts.contains(attribute($0, kAXValueAttribute) as? String ?? "") }) else {
        fail("no layout among \(buttons.count) pop-up buttons in \(windows.count) windows")
    }
    guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { fail("the pop-up button did not open") }
    for _ in 0..<40 {
        usleep(50_000)
        guard let menu = find(button, role: kAXMenuRole),
              let entry = (attribute(menu, kAXChildrenAttribute) as? [AXUIElement])?.first(where: { attribute($0, kAXTitleAttribute) as? String == title }) else { continue }
        guard AXUIElementPerformAction(entry, kAXPressAction as CFString) == .success else {
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            fail("the entry was refused")
        }
        return
    }
    // An open menu would keep the app from quitting.
    if let menu = find(button, role: kAXMenuRole) { AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
    fail("no entry \(title) in the pop-up button")
}

func items(_ pid: pid_t) {
    guard AXIsProcessTrusted() else { fail("accessibility is not granted to this process") }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    let (error, children) = extras(app)
    let panels = openWindows(pid).map { ["frame": box($0.frame), "content": panel(app, at: $0.frame) ?? [:]] as [String: Any] }
    printJSON(["error": Int(error.rawValue), "items": children.map { tree($0) }, "panels": panels])
}

func key(_ code: Int) {
    guard CGPreflightPostEventAccess() else { fail("posting events is not granted to this process") }
    let source = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)?.post(tap: .cghidEventTap)
        usleep(50_000)
    }
}

func click(_ x: Double, _ y: Double, _ pid: pid_t, hold: Int, first: CGPoint? = nil) {
    guard CGPreflightPostEventAccess() else { fail("posting events is not granted to this process") }
    let point = CGPoint(x: x, y: y)
    let source = CGEventSource(stateID: .hidSystemState)
    func post(_ type: CGEventType) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else {
            fail("could not make a mouse event")
        }
        if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
        event.post(tap: .cghidEventTap)
    }
    if let first {
        func send(_ type: CGEventType) {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: first, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        send(.mouseMoved)
        usleep(300_000)
        send(.leftMouseDown)
        usleep(80_000)
        send(.leftMouseUp)
    }
    // Move first and pause, then hold the button: 80 ms is what a hand does.
    post(.mouseMoved)
    usleep(300_000)
    func open() -> String {
        let now = openWindows(pid).map { "\($0.id) \(String(format: "%.1f", $0.alpha))" }.joined(separator: ", ")
        return now.isEmpty ? "none" : now
    }
    print(String(format: "click at x %g, y %g; below, ms after the press: open windows of the app (id, opacity), one line per change", x, y))
    print("before the press: \(open())")
    var last = "", released = false
    let start = DispatchTime.now().uptimeNanoseconds
    func elapsed() -> Int { Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) }
    post(.leftMouseDown)
    while elapsed() < hold + 1500 {
        if !released, elapsed() >= hold { post(.leftMouseUp); released = true; print("\(elapsed()): button released") }
        let now = open()
        if now != last { print("\(elapsed()): \(now)"); last = now }
        usleep(8_000)
    }
}

func widen() {
    let id = CGMainDisplayID()
    let modes = (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode] ?? []).filter { $0.isUsableForDesktopGUI() }
    guard let mode = modes.min(by: { abs($0.width - 1920) < abs($1.width - 1920) }) else { fail("the display names no mode") }
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success else { fail("no display configuration") }
    CGConfigureDisplayWithDisplayMode(config, id, mode, nil)
    let error = CGCompleteDisplayConfiguration(config, .forSession)
    guard error == .success else { fail("the mode was refused: \(error.rawValue)") }
    print("\(mode.width) x \(mode.height), of \(modes.count) modes")
}

func quit(_ pid: pid_t) {
    guard let app = NSRunningApplication(processIdentifier: pid) else { fail("no app with pid \(pid)") }
    guard app.terminate() else { fail("the quit request was not sent") }
    for _ in 0..<100 where kill(pid, 0) == 0 { usleep(100_000) }
    if kill(pid, 0) == 0 { fail("still running 10 s after the quit request") }
}

func front() {
    let app = NSWorkspace.shared.frontmostApplication
    print("\(app?.processIdentifier ?? 0) \(app?.bundleIdentifier ?? "-")")
}

func firstWindow(_ pid: pid_t) -> AXUIElement {
    guard AXIsProcessTrusted() else { fail("accessibility is not granted to this process") }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    guard let window = (attribute(app, kAXWindowsAttribute) as? [AXUIElement])?.first else { fail("pid \(pid) has no window") }
    return window
}

func text(_ pid: pid_t) {
    guard let area = find(firstWindow(pid), role: kAXTextAreaRole) else { fail("no text area") }
    print(attribute(area, kAXValueAttribute) as? String ?? "", terminator: "")
}

func fullscreen(_ pid: pid_t, _ on: Bool) {
    let error = AXUIElementSetAttributeValue(firstWindow(pid), "AXFullScreen" as CFString, on as CFBoolean)
    guard error == .success else { fail("full screen was refused: \(error.rawValue)") }
}

func move(_ x: Double, _ y: Double) {
    guard CGPreflightPostEventAccess() else { fail("posting events is not granted to this process") }
    CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(50_000)
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "choose", args.count == 3, let pid = pid_t(args[1]) { choose(pid, args[2]); exit(0) }
switch (args.first, args.dropFirst().compactMap(Double.init)) {
case ("system", _): system()
case ("widen", _): widen()
case ("windows", _): windows()
case ("onscreen", _): windows(.optionOnScreenOnly)
case ("front", _): front()
case ("text", let n) where n.count == 1: text(pid_t(n[0]))
case ("fullscreen", let n) where n.count == 2: fullscreen(pid_t(n[0]), n[1] != 0)
case ("move", let n) where n.count == 2: move(n[0], n[1])
case ("items", let n) where n.count == 1: items(pid_t(n[0]))
case ("click", let n) where [3, 4, 6].contains(n.count):
    click(n[0], n[1], pid_t(n[2]), hold: n.count > 3 ? Int(n[3]) : 80, first: n.count == 6 ? CGPoint(x: n[4], y: n[5]) : nil)
case ("key", let n) where n.count == 1: key(Int(n[0]))
case ("press", let n) where n.count == 2: press(pid_t(n[0]), Int(n[1]))
case ("quit", let n) where n.count == 1: quit(pid_t(n[0]))
default: fail("usage: menubar system | widen | windows | items <pid> | click <x> <y> <pid> [ms [x0 y0]] | key <code> | press <pid> <n> | choose <pid> <title> | quit <pid> | front | text <pid> | fullscreen <pid> <0|1> | move <x> <y>")
}
