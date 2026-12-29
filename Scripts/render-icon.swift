// SPDX-License-Identifier: MIT
// Usage: swift Scripts/render-icon.swift <out-dir>
// Writes <out-dir>/AppIcon.iconset/*.png (10 members, with Apple's 100 px margin), and the margin-free
// site assets favicon-32.png, apple-touch-icon.png (180) and og.png (1200x630).
// Same primitives and constants as Resources/AppIcon.svg; keep the two in sync.
import AppKit

let K: CGFloat = 1024
let inset: CGFloat = 100      // squircle origin in the 1024 canvas
let tile: CGFloat = 824       // squircle side
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((h >> 16) & 0xFF) / 255, CGFloat((h >> 8) & 0xFF) / 255, CGFloat(h & 0xFF) / 255, a])!
}
func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}

/// Draws the icon with its top-left at `origin` (in the context's y-up pixel space), `size` pixels square.
func drawIcon(_ c: CGContext, size: CGFloat, origin: CGPoint) {
    c.saveGState()
    c.translateBy(x: origin.x, y: origin.y)
    c.scaleBy(x: size / K, y: size / K)
    c.translateBy(x: 0, y: K); c.scaleBy(x: 1, y: -1)        // SVG coordinates from here on
    c.addPath(rrect(100, 100, 824, 824, 186)); c.clip()
    c.setFillColor(rgb(0xF3EBD9)); c.fill(CGRect(x: 100, y: 100, width: 824, height: 824))
    // Pulse M: an ECG trace whose peaks spell an M, running off both edges of the squircle (clipped).
    let pts = [(60, 612), (262, 612), (334, 352), (512, 556), (690, 352), (762, 612), (964, 612)].map { CGPoint(x: $0.0, y: $0.1) }
    c.setLineCap(.round); c.setLineJoin(.round)
    for (colour, width) in [(rgb(0x15151A), CGFloat(176)), (rgb(0xD7322D), CGFloat(100))] {
        c.setStrokeColor(colour); c.setLineWidth(width); c.addLines(between: pts); c.strokePath()
    }
    c.restoreGState()
}

/// Draws only the squircle, scaled so it fills `size` pixels square with its top-left at `origin` (D8).
func drawTile(_ c: CGContext, size: CGFloat, origin: CGPoint) {
    let s = size / tile
    drawIcon(c, size: K * s, origin: CGPoint(x: origin.x - inset * s, y: origin.y - inset * s))
}

func render(width: Int, height: Int, _ draw: (CGContext) -> Void) -> Data {
    let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.clear(CGRect(x: 0, y: 0, width: width, height: height))
    c.setShouldAntialias(true); c.setAllowsAntialiasing(true)
    draw(c)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

func write(_ data: Data, _ path: String) throws {
    try data.write(to: URL(fileURLWithPath: path)); print("wrote \(path)")
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".build/icon"
let iconset = "\(out)/AppIcon.iconset"
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

let members: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in members {
    try write(render(width: px, height: px) { drawIcon($0, size: CGFloat(px), origin: .zero) }, "\(iconset)/\(name).png")
}
try write(render(width: 32, height: 32) { drawTile($0, size: 32, origin: .zero) }, "\(out)/favicon-32.png")
try write(render(width: 180, height: 180) { drawTile($0, size: 180, origin: .zero) }, "\(out)/apple-touch-icon.png")

// Open Graph card, in the site's look: cream graph paper, the icon's outlined red line across the lower part
// ending in the M, the name and the description above it. Shapes are placed with y down (flipped below);
// text is drawn in the context's y-up space: draw(in:) lays lines from the rect's top edge downward.
try write(render(width: 1200, height: 630) { c in
    c.setFillColor(rgb(0xF3EBD9)); c.fill(CGRect(x: 0, y: 0, width: 1200, height: 630))
    c.saveGState()
    c.translateBy(x: 0, y: 630); c.scaleBy(x: 1, y: -1)
    c.setFillColor(rgb(0xE6DCC4))
    for x in stride(from: 48, to: 1200, by: 48) { c.fill(CGRect(x: x, y: 0, width: 1, height: 630)) }
    for y in stride(from: 48, to: 630, by: 48) { c.fill(CGRect(x: 0, y: y, width: 1200, height: 1)) }
    // The same trace as the home page's, moved down into the card.
    let trace = [(-30, 210), (120, 210), (160, 176), (205, 214), (262, 120), (312, 208), (470, 208), (512, 160), (556, 210),
                 (700, 210), (742, 184), (780, 210), (905, 210), (945, 66), (1043, 180), (1141, 66), (1181, 210), (1290, 210)]
        .map { CGPoint(x: $0.0 - 30, y: $0.1 + 334) }
    c.setLineCap(.round); c.setLineJoin(.round)
    for (colour, width) in [(rgb(0x15151A), CGFloat(66)), (rgb(0xD7322D), CGFloat(38))] {
        c.setStrokeColor(colour); c.setLineWidth(width); c.addLines(between: trace); c.strokePath()
    }
    c.restoreGState()
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    let ink = NSColor(cgColor: rgb(0x15151A))!
    let title = NSAttributedString(string: "mtats", attributes: [
        .font: NSFont.systemFont(ofSize: 148, weight: .heavy, width: .expanded),
        .foregroundColor: ink, .kern: -3.0])
    let tagline = NSAttributedString(string: "A small system monitor\nfor your Mac's menu bar", attributes: [
        .font: NSFont.systemFont(ofSize: 52, weight: .semibold, width: .expanded),
        .foregroundColor: ink])
    title.draw(at: NSPoint(x: 72, y: 400))
    tagline.draw(in: NSRect(x: 80, y: 250, width: 1100, height: 140))
    NSGraphicsContext.restoreGraphicsState()
}, "\(out)/og.png")
