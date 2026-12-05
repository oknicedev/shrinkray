// Draws ShrinkRay's artwork with Core Graphics.
//   swift draw.swift icon <out.png>             1024×1024 app icon master
//   swift draw.swift dmg  <out.png> <scale>     DMG window background (660×500 pt)
//   swift draw.swift og   <out.png>             social preview for the website (1200×630)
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

// DMG window: light, airy, on brand. Icons (100 pt) sit at x=170 and x=490, y=180
// from the top; the read-me sits at x=330, y=390.
func drawDMG(_ c: CGContext, scale k: CGFloat) {
    let w = 660 * k, h = 500 * k
    c.drawLinearGradient(gradient([color(0xFFFBF7), color(0xFFF1F8), color(0xEFFBF9)]),
                         start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])

    // Halftone field rising from the bottom edge, pink on the left fading to teal.
    let spacing = 15 * k
    var row = 0
    var y: CGFloat = 0
    while y < h * 0.55 {
        var x = row % 2 == 0 ? 0 : spacing / 2
        while x < w + spacing {
            let fall = 1 - y / (h * 0.55)
            let wave = 0.5 + 0.5 * sin(Double(x / k) * 0.035 + Double(y / k) * 0.05)
            let r = spacing * 0.36 * fall * (0.45 + 0.55 * wave)
            if r > 0.5 * k {
                let mix = x / w
                c.setFillColor(color(mix < 0.5 ? pink : teal, 0.10 + 0.16 * fall))
                c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            x += spacing
        }
        y += spacing; row += 1
    }
    // Soft glow behind each icon.
    for (cx, hex) in [(170 as CGFloat, pink), (490, teal)] {
        let p = CGPoint(x: cx * k, y: h - 180 * k)
        c.drawRadialGradient(gradient([color(hex, 0.16), color(hex, 0)]), startCenter: p, startRadius: 0,
                             endCenter: p, endRadius: 110 * k, options: [])
    }

    // The ray: a train of rounded squares that shrink as they travel toward
    // Applications, pink to amber. The app gets "shrunk" on its way in.
    let count = 6
    let fromX: CGFloat = 250, toX: CGFloat = 398
    for i in 0..<count {
        let t = CGFloat(i) / CGFloat(count - 1)
        let size = (26 - 16 * t) * k
        let cx = (fromX + (toX - fromX) * t) * k
        let cy = h - 180 * k + sin(t * .pi) * 14 * k
        let r = CGRect(x: cx - size / 2, y: cy - size / 2, width: size, height: size)
        let path = CGPath(roundedRect: r, cornerWidth: size * 0.28, cornerHeight: size * 0.28, transform: nil)
        let col = blend(pink, amber, t)
        c.saveGState()
        c.setShadow(offset: .zero, blur: 8 * k, color: color(col, 0.55))
        c.addPath(path); c.setStrokeColor(color(col, 0.35 + 0.6 * t)); c.setLineWidth(max(1.6, 3.4 - 1.6 * t) * k)
        c.strokePath()
        c.restoreGState()
    }
    // Chevron head in amber, then the teal core it lands on.
    let tip = CGPoint(x: 424 * k, y: h - 180 * k)
    c.setLineCap(.round); c.setLineJoin(.round)
    c.setStrokeColor(color(amber)); c.setLineWidth(4.5 * k)
    c.move(to: CGPoint(x: tip.x - 11 * k, y: tip.y + 12 * k))
    c.addLine(to: tip)
    c.addLine(to: CGPoint(x: tip.x - 11 * k, y: tip.y - 12 * k))
    c.strokePath()

    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, hex: UInt32, alpha: CGFloat, y: CGFloat) {
        let attr = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size * k, weight: weight),
            .foregroundColor: NSColor(cgColor: color(hex, alpha))!,
        ])
        let sz = attr.size()
        attr.draw(at: CGPoint(x: (w - sz.width) / 2, y: h - y * k - sz.height / 2))
    }
    // Title with the brand's off-register pink/teal ghosts.
    text("Install ShrinkRay", size: 24, weight: .bold, hex: pink, alpha: 0.55, y: 51.5)
    c.saveGState(); c.translateBy(x: 2.4 * k, y: 0)
    text("Install ShrinkRay", size: 24, weight: .bold, hex: teal, alpha: 0.55, y: 52)
    c.restoreGState()
    c.saveGState(); c.translateBy(x: 1.2 * k, y: 0)
    text("Install ShrinkRay", size: 24, weight: .bold, hex: night, alpha: 0.92, y: 52)
    c.restoreGState()
    text("Drag the app onto the Applications folder", size: 13, weight: .regular, hex: night, alpha: 0.55, y: 84)
    text("Then drag any file to the top of your screen. OK, nice!", size: 12, weight: .medium, hex: 0xC4128A, alpha: 0.8, y: 292)
    c.setStrokeColor(color(night, 0.10)); c.setLineWidth(1 * k)
    c.move(to: CGPoint(x: 230 * k, y: h - 325 * k)); c.addLine(to: CGPoint(x: 430 * k, y: h - 325 * k)); c.strokePath()
}

func drawOG(_ c: CGContext) {
    let w: CGFloat = 1200, h: CGFloat = 630
    c.drawLinearGradient(gradient([color(0x06302C), color(night), color(0x021614)]),
                         start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
    let spacing: CGFloat = 22
    var row = 0
    var y: CGFloat = 0
    while y < h + spacing {
        var x = row % 2 == 0 ? 0 : spacing / 2
        while x < w + spacing {
            let d = hypot(x - 300, y - 315) / 900
            let wave = 0.5 + 0.5 * sin(Double(d) * 40)
            let r = spacing * 0.3 * max(0, 1 - d) * (0.4 + 0.6 * wave)
            if r > 0.5 {
                c.setFillColor(color(x < w / 2 ? pink : amber, 0.10 + 0.22 * (1 - d)))
                c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            x += spacing
        }
        y += spacing; row += 1
    }
    c.saveGState()
    c.translateBy(x: 70, y: 105)
    drawIcon(c, 420)
    c.restoreGState()
    func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ hex: UInt32, _ a: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                   .foregroundColor: NSColor(cgColor: color(hex, a))!]).draw(at: CGPoint(x: x, y: y))
    }
    text("Drag it up.", 76, .heavy, pink, 0.7, 547, 352); text("Drag it up.", 76, .heavy, teal, 0.7, 553, 352)
    text("Drag it up.", 76, .heavy, ink, 1, 550, 352)
    text("Get it back", 76, .heavy, ink, 1, 550, 262)
    text("smaller.", 76, .heavy, amber, 1, 550, 172)
    text("ShrinkRay · a free menu bar app for Mac", 26, .medium, ink, 0.65, 553, 120)
}

func blend(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> UInt32 {
    func ch(_ v: UInt32, _ s: UInt32) -> CGFloat { CGFloat((v >> s) & 0xff) }
    func mix(_ s: UInt32) -> UInt32 { UInt32(ch(a, s) + (ch(b, s) - ch(a, s)) * t) << s }
    return mix(16) | mix(8) | mix(0)
}

func render(_ pw: Int, _ ph: Int, _ out: String, _ draw: (CGContext) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    draw(ctx.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
}

let args = CommandLine.arguments
switch args.count >= 3 ? args[1] : "" {
case "icon":
    render(1024, 1024, args[2]) { drawIcon($0, 1024) }
case "og":
    render(1200, 630, args[2]) { drawOG($0) }
case "dmg":
    let k = CGFloat(Double(args.count > 3 ? args[3] : "1") ?? 1)
    render(Int(660 * k), Int(500 * k), args[2]) { drawDMG($0, scale: k) }
default:
    print("usage: draw.swift icon|dmg <out.png> [scale]"); exit(1)
}
