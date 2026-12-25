// SPDX-License-Identifier: MIT
// Looks at the menu bar from outside the app and clicks it. Used by look.sh; prints JSON.
//   menubar system            displays, notch, and what this process is allowed to do
//   menubar windows           every window the window server knows, front to back
//   menubar items <pid>       the app's status items and their panels, through accessibility
//   menubar click <x> <y>     one left click (points, origin top left)
//   menubar quit <pid>        asks the app to quit, as the Dock would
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
    printJSON(["screens": screens, "screenCapture": CGPreflightScreenCaptureAccess(),
               "postEvents": CGPreflightPostEventAccess(), "accessibility": AXIsProcessTrusted()])
}

func windows() {
    let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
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
    if let rect = frame(element) { node["frame"] = box(rect) }
    if depth < 8, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement], !children.isEmpty {
        node["children"] = children.map { tree($0, depth: depth + 1) }
    }
    return node
}

func items(_ pid: pid_t) {
    guard AXIsProcessTrusted() else { fail("accessibility is not granted to this process") }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    var bar: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar)
    let windows = (attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).map { tree($0) }
    guard error == .success, let bar else { printJSON(["error": Int(error.rawValue), "items": [], "windows": windows]); return }
    let children = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []
    printJSON(["error": 0, "items": children.map { tree($0) }, "windows": windows])
}

func click(_ x: Double, _ y: Double) {
    guard CGPreflightPostEventAccess() else { fail("posting events is not granted to this process") }
    let point = CGPoint(x: x, y: y)
    let source = CGEventSource(stateID: .hidSystemState)
    // Move first and pause: a press that lands before the pointer does is not what a hand produces.
    for (type, pause) in [(CGEventType.mouseMoved, 300_000), (.leftMouseDown, 80_000), (.leftMouseUp, 0)] {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else {
            fail("could not make a mouse event")
        }
        if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
        event.post(tap: .cghidEventTap)
        usleep(useconds_t(pause))
    }
}

func quit(_ pid: pid_t) {
    guard let app = NSRunningApplication(processIdentifier: pid) else { fail("no app with pid \(pid)") }
    guard app.terminate() else { fail("the quit request was not sent") }
    for _ in 0..<100 where kill(pid, 0) == 0 { usleep(100_000) }
    if kill(pid, 0) == 0 { fail("still running 10 s after the quit request") }
}

let args = Array(CommandLine.arguments.dropFirst())
switch (args.first, args.dropFirst().compactMap(Double.init)) {
case ("system", _): system()
case ("windows", _): windows()
case ("items", let n) where n.count == 1: items(pid_t(n[0]))
case ("click", let n) where n.count == 2: click(n[0], n[1])
case ("quit", let n) where n.count == 1: quit(pid_t(n[0]))
default: fail("usage: menubar system | windows | items <pid> | click <x> <y> | quit <pid>")
}
