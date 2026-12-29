// SPDX-License-Identifier: MIT
// Usage: swift Scripts/dmg/render-background.swift <out-dir>
// Draws the picture behind the DMG window, as <out-dir>/background.png (640x400) and background@2x.png.
// Positions are in points from the top left, and match the icon places in make-layout.py.
// Finder writes the icon names in black over a picture, in dark mode too (seen on macOS 26), so the paper stays light.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let W: CGFloat = 640, H: CGFloat = 400
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ h: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((h >> 16) & 0xFF) / 255, CGFloat((h >> 8) & 0xFF) / 255, CGFloat(h & 0xFF) / 255, 1])!
}
let paper = rgb(0xFBF7EC), ink = rgb(0x15151A), red = rgb(0xD7322D)

for (scale, name) in [(1, "background.png"), (2, "background@2x.png")] {
    let c = CGContext(data: nil, width: Int(W) * scale, height: Int(H) * scale, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    c.setFillColor(paper); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
    c.translateBy(x: 0, y: H); c.scaleBy(x: 1, y: -1) // y down from here on

    // The arrow: the icon's red trace with its ink edge.
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 267, y: 190)); arrow.addLine(to: CGPoint(x: 370, y: 190))
    arrow.move(to: CGPoint(x: 345, y: 165)); arrow.addLine(to: CGPoint(x: 372, y: 190)); arrow.addLine(to: CGPoint(x: 345, y: 215))
    c.setLineCap(.round); c.setLineJoin(.round)
    for (colour, width) in [(ink, CGFloat(19)), (red, CGFloat(11))] {
        c.addPath(arrow); c.setStrokeColor(colour); c.setLineWidth(width); c.strokePath()
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    let line = NSAttributedString(string: "Drag mtats to Applications", attributes: [
        .font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor(cgColor: ink)!])
    line.draw(at: NSPoint(x: (W - line.size().width) / 2, y: 46))
    // Seen before the drag: a Mac that cannot run the app shows only a barred icon. test-min-macos.sh checks the number;
    // after changing it, remake the committed picture with make-window.sh.
    let needs = NSAttributedString(string: "Needs macOS 26 or later and Apple silicon", attributes: [
        .font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor(cgColor: ink)!])
    needs.draw(at: NSPoint(x: (W - needs.size().width) / 2, y: 336))
    NSGraphicsContext.restoreGraphicsState()

    let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    try! png.write(to: out.appendingPathComponent(name))
}
