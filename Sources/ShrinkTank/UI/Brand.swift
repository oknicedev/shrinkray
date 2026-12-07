import AppKit
import SwiftUI

/// OK, nice! accents on top of a native Mac UI. Surfaces, text and controls are the
/// system's own (and follow light/dark mode); the brand shows up as accent color, the
/// ray glyph, the savings badge and the "OK, nice!" moment.
enum Brand {
    static let pink = Color(hex: 0xFF2FB9)
    static let teal = Color(hex: 0x12C9B6)
    static let amber = Color(hex: 0xFFB627)
    static let night = Color(hex: 0x03211F)

    static let nsPink = NSColor(srgbRed: 1, green: 0x2F / 255, blue: 0xB9 / 255, alpha: 1)

    static let ray = LinearGradient(colors: [pink, amber], startPoint: .leading, endPoint: .trailing)
    static let rayFull = LinearGradient(colors: [pink, amber, teal], startPoint: .leading, endPoint: .trailing)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// The site's signature look, used sparingly: text with pink and teal ghosts slightly
/// off register. `jitter` > 0 makes the ghosts twitch.
struct GlitchText: View {
    let text: String
    var size: CGFloat = 24
    var weight: Font.Weight = .heavy
    var offset: CGFloat = 1.2
    var jitter: Double = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: jitter == 0)) { t in
            let phase = t.date.timeIntervalSinceReferenceDate
            let j = jitter == 0 ? 0 : CGFloat(sin(phase * 31) * sin(phase * 7.3)) * CGFloat(jitter) * 2
            ZStack {
                label.foregroundStyle(Brand.pink.opacity(0.75)).offset(x: -offset - j, y: j * 0.3)
                label.foregroundStyle(Brand.teal.opacity(0.75)).offset(x: offset + j, y: -j * 0.3)
                label.foregroundStyle(.primary)
            }
            .compositingGroup()
        }
    }

    private var label: some View {
        Text(text).font(.system(size: size, weight: weight)).fixedSize()
    }
}

/// Animated halftone dot field (the site's hero texture). Used as a faint flourish only.
struct Halftone: View {
    var spacing: CGFloat = 11
    var origin: UnitPoint = .top
    var energy: Double = 0
    var paused = false
    var fade: Bool = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: paused)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in draw(ctx, size, t) }
        }
        .allowsHitTesting(false)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        let ox = Double(size.width * origin.x), oy = Double(size.height * origin.y)
        let sp = Double(spacing)
        let maxR = sp * 0.34
        let speed = 1.4 + energy * 3
        let cols = Int(Double(size.width) / sp) + 2
        let rows = Int(Double(size.height) / sp) + 2
        let width = max(1, Double(size.width))
        let diag = hypot(Double(size.width), Double(size.height))
        let energyScale = 0.75 + 0.45 * energy
        for row in 0..<rows {
            let y = Double(row) * sp
            let shift = row % 2 == 0 ? 0 : sp / 2
            for col in 0..<cols {
                let x = Double(col) * sp + shift
                let d = hypot(x - ox, y - oy)
                let wave = 0.5 + 0.5 * sin(d * 0.045 - t * speed)
                let falloff: Double = fade ? max(0, 1 - d / diag * 1.25) : 1
                let r = maxR * (0.25 + 0.75 * wave) * (0.35 + 0.65 * falloff) * energyScale
                if r <= 0.35 { continue }
                let base: Color = x / width < 0.5 ? Brand.pink : Brand.amber
                let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(base.opacity(0.15 + 0.45 * falloff * wave)))
            }
        }
    }
}

/// The ShrinkTank mark (Tunnel): rounded squares stepping down in size and drifting
/// right, pink to amber, ending in a bright core. Active, the frames stream inward.
struct RayGlyph: View {
    var size: CGFloat = 56
    var active = false
    var paused = false

    // On a 100-unit grid: centre x, centre y, side. The last entry is the core.
    private static let frames: [(CGFloat, CGFloat, CGFloat)] = [(50, 50, 84), (55, 50, 60), (60, 50, 40), (64, 49, 22)]
    private static let colors: [Color] = [Brand.pink, Color(hex: 0xFF6F86), Color(hex: 0xFF9350), Brand.amber]
    private static let core: (CGFloat, CGFloat, CGFloat) = (66.5, 48.5, 11)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: paused || !active)) { tl in
            let t = active ? tl.date.timeIntervalSinceReferenceDate : 0
            let u = size / 100
            ZStack(alignment: .topLeading) {
                ForEach(0..<4, id: \.self) { i in
                    let f = frame(i, t)
                    RoundedRectangle(cornerRadius: f.side * 0.26 * u, style: .continuous)
                        .stroke(Self.colors[i], lineWidth: max(1.2, size * 0.05))
                        .frame(width: f.side * u, height: f.side * u)
                        .opacity(f.opacity)
                        .offset(x: (f.x - f.side / 2) * u, y: (f.y - f.side / 2) * u)
                }
                let c = Self.core
                RoundedRectangle(cornerRadius: c.2 * 0.28 * u, style: .continuous)
                    .fill(Brand.teal)
                    .frame(width: c.2 * u, height: c.2 * u)
                    .shadow(color: Brand.teal.opacity(0.7), radius: active ? 6 : 2)
                    .offset(x: (c.0 - c.2 / 2) * u, y: (c.1 - c.2 / 2) * u)
            }
            .frame(width: size, height: size, alignment: .topLeading)
        }
    }

    /// At rest, frame i sits where the mark draws it. Active, each frame travels the
    /// whole tunnel, outer to inner, a quarter cycle behind the one before.
    private func frame(_ i: Int, _ t: Double) -> (x: CGFloat, y: CGFloat, side: CGFloat, opacity: Double) {
        guard active else { let f = Self.frames[i]; return (f.0, f.1, f.2, 1) }
        let p = CGFloat((t * 0.9 + Double(i) / 4).truncatingRemainder(dividingBy: 1))
        let a = Self.frames[0], b = Self.frames[3]
        return (a.0 + (b.0 - a.0) * p, a.1 + (b.1 - a.1) * p, a.2 + (b.2 - a.2) * p, sin(Double(p) * .pi))
    }
}

/// Behind-window material for borderless panels. Follows the system appearance.
struct Blur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// A native floating surface: system material, hairline edge, soft shadow.
struct Glass: ViewModifier {
    var corner: CGFloat = 16
    var material: NSVisualEffectView.Material = .popover

    func body(content: Content) -> some View {
        content
            .background(Blur(material: material))
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}

extension View {
    func glass(corner: CGFloat = 16, material: NSVisualEffectView.Material = .popover) -> some View {
        modifier(Glass(corner: corner, material: material))
    }

    func pressable() -> some View { buttonStyle(PressStyle()) }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// The app's icon, for About and onboarding.
struct AppIcon: View {
    var size: CGFloat = 64
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: size, height: size)
    }
}
