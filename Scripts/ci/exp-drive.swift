// SPDX-License-Identifier: MIT
// Throwaway experiment: posts presses and reads windows. Never merged.
//   drive press <x> <y> <hold ms> <pid>  prints: down-uptime up-uptime window-count-1s-after
//   drive axpress <pid>                  AXPress on the app's first status item; prints: uptime result window-count
//   drive windows <pid>                  the app's open windows larger than a status item
//   drive front <pid>                    the front window's title and every text in it
//   drive screen                         width height of the main display
import AppKit
import ApplicationServices

func now() -> Double { ProcessInfo.processInfo.systemUptime }

func windowCount(_ pid: pid_t) -> Int {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.filter { info in
        guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
              let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
        else { return false }
        return bounds.width > 80 && bounds.height > 60
    }.count
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func press(_ x: Double, _ y: Double, _ hold: Double, _ pid: pid_t) {
    let point = CGPoint(x: x, y: y)
    let source = CGEventSource(stateID: .hidSystemState)
    func post(_ type: CGEventType) {
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
        if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
        event.post(tap: .cghidEventTap)
    }
    post(.mouseMoved)
    usleep(150_000)
    let down = now()
    post(.leftMouseDown)
    while now() - down < hold / 1000 { usleep(2_000) }
    let up = now()
    post(.leftMouseUp)
    usleep(1_000_000)
    print(String(format: "%.4f %.4f %d", down, up, windowCount(pid)))
}

func axpress(_ pid: pid_t) {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    guard let bar = attribute(app, "AXExtrasMenuBar"),
          let item = (attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement])?.first else {
        print(String(format: "%.4f no-item 0", now())); return
    }
    let at = now()
    let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
    usleep(1_000_000)
    print(String(format: "%.4f %d %d", at, result.rawValue, windowCount(pid)))
}

func texts(_ element: AXUIElement, depth: Int, into lines: inout [String]) {
    for name in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
        if let text = attribute(element, name) as? String, !text.isEmpty, lines.count < 300 {
            lines.append("\(String(repeating: " ", count: depth))\(attribute(element, kAXRoleAttribute) as? String ?? "?") \(text)")
        }
    }
    if depth < 16, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
        for child in children { texts(child, depth: depth + 1, into: &lines) }
    }
}

func front(_ pid: pid_t) {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    let window = attribute(app, kAXFocusedWindowAttribute) ?? (attribute(app, kAXWindowsAttribute) as? [AXUIElement])?.first
    guard let window else { print("no window"); return }
    let element = window as! AXUIElement
    print("FRONT WINDOW TITLE: \(attribute(element, kAXTitleAttribute) as? String ?? "")")
    var lines: [String] = []
    texts(element, depth: 0, into: &lines)
    print(lines.joined(separator: "\n"))
}

let args = Array(CommandLine.arguments.dropFirst())
let numbers = args.dropFirst().compactMap(Double.init)
switch args.first {
case "press": press(numbers[0], numbers[1], numbers[2], pid_t(numbers[3]))
case "axpress": axpress(pid_t(numbers[0]))
case "windows": print(windowCount(pid_t(numbers[0])))
case "front": front(pid_t(numbers[0]))
case "screen": let b = CGDisplayBounds(CGMainDisplayID()); print(Int(b.width), Int(b.height))
default: exit(2)
}
