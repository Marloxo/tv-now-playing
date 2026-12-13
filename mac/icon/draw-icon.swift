// Draws the app icon: the Dynamic Island, with artwork and sound bars, on deep indigo.
// usage: ./make-icon.sh (renders every size and builds AppIcon.icns). Direct: swift draw-icon.swift <out.png> <pixels>
// macOS icon grid: an 824 pt rounded square centred on a 1024 canvas, with a soft drop shadow.
import AppKit

let out = CommandLine.arguments[1]
let px = Int(CommandLine.arguments[2])!

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func pill(_ r: NSRect) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2) }

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)

let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
let drop = NSShadow()
drop.shadowColor = NSColor(white: 0, alpha: 0.3)
drop.shadowOffset = NSSize(width: 0, height: -10)
drop.shadowBlurRadius = 24
drop.set()
color(0x1E1B4B).setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

NSGraphicsContext.saveGraphicsState()
shape.addClip()
NSGradient(colors: [color(0x3730A3), color(0x1E1B4B), color(0x0B1023)], atLocations: [0, 0.55, 1], colorSpace: .sRGB)!
    .draw(in: shape, angle: -90)
// cyan light spilling from under the island
NSGradient(colors: [color(0x22D3EE, 0.38), color(0x22D3EE, 0)])!
    .draw(fromCenter: NSPoint(x: 512, y: 500), radius: 0, toCenter: NSPoint(x: 512, y: 500), radius: 400, options: [])
NSGraphicsContext.restoreGraphicsState()
// the island, thick enough to stay a clear pill at 16 px
let island = NSRect(x: 164, y: 410, width: 696, height: 204)
NSColor.black.setFill()
pill(island).fill()
color(0xFFFFFF, 0.08).setStroke()
let rim = pill(island.insetBy(dx: 1.5, dy: 1.5))
rim.lineWidth = 3
rim.stroke()

let art = NSRect(x: island.minX + 46, y: island.minY + 42, width: 120, height: 120)
let artPath = NSBezierPath(roundedRect: art, xRadius: 30, yRadius: 30)
NSGradient(colors: [color(0xFBBF24), color(0xF97316), color(0xE11D48)])!.draw(in: artPath, angle: -50)
// a small TV on the artwork: what is playing comes from the TV
NSColor.white.withAlphaComponent(0.92).setStroke()
let tv = NSBezierPath(roundedRect: NSRect(x: art.minX + 26, y: art.minY + 38, width: 68, height: 48), xRadius: 10, yRadius: 10)
tv.lineWidth = 9
tv.stroke()
NSColor.white.withAlphaComponent(0.92).setFill()
pill(NSRect(x: art.midX - 16, y: art.minY + 22, width: 32, height: 8)).fill()

let heights: [CGFloat] = [0.38, 0.8, 0.55, 1, 0.68, 0.42]
let barArea = NSRect(x: island.maxX - 262, y: island.minY + 46, width: 196, height: 112)
let w = barArea.width / CGFloat(heights.count * 2 - 1)
for (i, h) in heights.enumerated() {
    let bh = barArea.height * h
    let r = NSRect(x: barArea.minX + CGFloat(i) * w * 2, y: barArea.midY - bh / 2, width: w, height: bh)
    NSGradient(colors: [color(0x67E8F9), color(0x22D3EE)])!.draw(in: pill(r), angle: -90)
}

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
