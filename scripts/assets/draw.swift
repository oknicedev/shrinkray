// Draws ShrinkRay's app icon with Core Graphics.
//   swift draw.swift icon <out.png>    1024×1024 master
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
}

let night: UInt32 = 0x03211F, deep: UInt32 = 0x011513, pink: UInt32 = 0xFF2FB9
let teal: UInt32 = 0x12C9B6, amber: UInt32 = 0xFFB627, ink: UInt32 = 0xE6FFF8

func drawIcon(_ c: CGContext, _ s: CGFloat) {
    let k = s / 1024
    let tile = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185 * k, cornerHeight: 185 * k, transform: nil)

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 28 * k, color: color(0, 0.4))
    c.addPath(tilePath); c.setFillColor(color(night)); c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(tilePath); c.clip()
    c.drawLinearGradient(gradient([color(0x064A44), color(night), color(deep)]),
                         start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])

    // Halftone field radiating from the centre: dots grow toward the core.
    let center = CGPoint(x: tile.midX, y: tile.midY)
    let spacing = 34 * k
    var row = 0
    var y = tile.minY
    while y < tile.maxY + spacing {
        var x = tile.minX + (row % 2 == 0 ? 0 : spacing / 2)
        while x < tile.maxX + spacing {
            let d = hypot(x - center.x, y - center.y) / (tile.width * 0.72)
            let r = spacing * 0.42 * max(0, 1 - d) * (0.55 + 0.45 * sin(Double(d) * 18).magnitude)
            if r > 0.8 * k {
                let mix = (x - tile.minX) / tile.width
                c.setFillColor(color(mix < 0.5 ? pink : teal, 0.32 + 0.3 * (1 - d)))
                c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            x += spacing
        }
        y += spacing; row += 1
    }
    // Soft top highlight
    c.drawRadialGradient(gradient([color(0xFFFFFF, 0.16), color(0xFFFFFF, 0)]),
                         startCenter: CGPoint(x: tile.midX, y: tile.maxY), startRadius: 0,
                         endCenter: CGPoint(x: tile.midX, y: tile.maxY), endRadius: 600 * k, options: [])
    c.restoreGState()

    // Nested squares closing in on a glowing core, with pink/teal chromatic offsets.
    let sizes: [CGFloat] = [520, 380, 250]
    let strokes: [UInt32] = [pink, amber, pink]
    for (i, size) in sizes.enumerated() {
        let r = CGRect(x: center.x - size * k / 2, y: center.y - size * k / 2, width: size * k, height: size * k)
        let corner = size * 0.24 * k
        let path = CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil)
        let width = (34 - CGFloat(i) * 6) * k
        for (dx, col) in [(-9 * k, pink), (9 * k, teal)] where i == 0 {
            c.saveGState()
            c.translateBy(x: dx, y: 0)
            c.addPath(path); c.setStrokeColor(color(col, 0.55)); c.setLineWidth(width); c.strokePath()
            c.restoreGState()
        }
        c.saveGState()
        c.setShadow(offset: .zero, blur: 30 * k, color: color(strokes[i], 0.8))
        c.addPath(path); c.setStrokeColor(color(i == 0 ? ink : strokes[i])); c.setLineWidth(width); c.strokePath()
        c.restoreGState()
    }
    let core = CGRect(x: center.x - 60 * k, y: center.y - 60 * k, width: 120 * k, height: 120 * k)
    c.saveGState()
    c.setShadow(offset: .zero, blur: 60 * k, color: color(teal, 1))
    c.addPath(CGPath(roundedRect: core, cornerWidth: 26 * k, cornerHeight: 26 * k, transform: nil))
    c.setFillColor(color(teal)); c.fillPath()
    c.restoreGState()
}

let args = CommandLine.arguments
guard args.count >= 3, args[1] == "icon" else { print("usage: draw.swift icon <out.png>"); exit(1) }
let px = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
drawIcon(ctx.cgContext, CGFloat(px))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
