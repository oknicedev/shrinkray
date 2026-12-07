import AppKit
import SwiftUI

/// First launch: say hi, show the gesture, set up the toolkit, offer ffmpeg.
struct OnboardingView: View {
    @ObservedObject var tools = ToolManager.shared
    @State private var step = 0
    @State private var startAtLogin = true
    var finish: (Bool) -> Void

    var body: some View {
        Group {
            if step == 0 {
                hello.transition(.asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
            } else {
                toolkit.transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(width: 600, height: 540)
    }

    // MARK: Step 1

    private var hello: some View {
        VStack(spacing: 16) {
            GestureDemo()
                .frame(height: 200)
                .padding(.horizontal, 40)
                .padding(.top, 36)
            GlitchText(text: "Welcome to ShrinkTank", size: 28, weight: .bold, offset: 1.4, jitter: 0.3)
            Text("Drag anything toward the top of your screen.\nShrinkTank catches it and gives back something smaller.")
                .multilineTextAlignment(.center)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
            HStack(spacing: 8) {
                feature("film", "Videos", "Smaller, crisp")
                feature("photo", "Images", "Lossless")
                feature("doc.richtext", "PDFs & docs", "Leaner")
                feature("archivebox", "Many files", "One zip")
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Continue") {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { step = 1 }
                    Task { await tools.installAutomatic() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Brand.ray)
                .frame(height: 24)
            Text(title).font(.system(size: 12, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(width: 120, height: 76)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    // MARK: Step 2

    private var toolkit: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Setting up your toolkit").font(.system(size: 22, weight: .bold))
                Text("A few small open-source helpers do the heavy lifting. They’re installing now.")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)

            Form {
                Section {
                    ForEach(ToolSpec.all.filter(\.automatic), id: \.id) { spec in ToolRow(spec: spec) }
                }
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "film.stack").font(.system(size: 20)).foregroundStyle(Brand.ray).frame(width: 28)
                        RowLabel("Want the best video compression?",
                                 tools.state(.ffmpeg).isInstalled
                                    ? "ffmpeg is already here. Videos get the good stuff."
                                    : "ffmpeg makes videos about 30% smaller at the same quality. ≈90 MB, optional.")
                        Spacer()
                        ToolActionButton(tool: .ffmpeg)
                    }
                    if case .installing(let note, let p) = tools.state(.ffmpeg) {
                        ProgressView(value: p ?? 0) { EmptyView() } currentValueLabel: { Text(note).font(.caption) }
                    }
                }
                Section {
                    Toggle(isOn: $startAtLogin) {
                        RowLabel("Start ShrinkTank at login", "It waits in the menu bar and uses nothing until you drop something.")
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Text(tools.anyBusy ? "You can start already. Installs finish in the background." : "All set.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Start Shrinking") { finish(startAtLogin) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
    }
}

/// A tiny looping animation of the gesture: a file floats up to the top edge,
/// the card slides out, catches it, and spits out a smaller one.
struct GestureDemo: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4.2)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let travel = min(1, t / 1.4)
                let eased = 1 - pow(1 - travel, 3)
                let cardIn = smooth((t - 0.8) / 0.4)
                let caught = smooth((t - 1.4) / 0.25)
                let result = smooth((t - 2.0) / 0.35)
                let fadeOut = 1 - smooth((t - 3.6) / 0.5)

                ZStack {
                    // A little desktop
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Brand.teal.opacity(0.25), Brand.pink.opacity(0.18)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                    Rectangle().fill(.regularMaterial).frame(height: 14)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Card
                    HStack(spacing: 10) {
                        RayGlyph(size: 24, active: caught > 0 && result < 1)
                        Text(result > 0.5 ? "OK, nice!" : "Drop to shrink")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        if result > 0 {
                            SavingsBadge(percent: 82).scaleEffect(0.5 + 0.5 * result)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(width: 220, height: 46)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(caught > 0 && result < 1 ? AnyShapeStyle(Brand.rayFull) : AnyShapeStyle(Color.primary.opacity(0.1)), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    .scaleEffect(1 + 0.05 * caught * (1 - result))
                    .position(x: w / 2, y: 22 + 26 * cardIn - 60 * (1 - cardIn))
                    .opacity(cardIn * fadeOut)

                    fileIcon(big: true)
                        .position(x: w / 2 + 70 * (1 - eased), y: h - 30 - (h - 80) * eased)
                        .scaleEffect(1 - 0.6 * caught)
                        .opacity((1 - caught) * (t < 3.6 ? 1 : 0))

                    fileIcon(big: false)
                        .position(x: w / 2 + 150 * result, y: 50 + 40 * result)
                        .opacity(result * fadeOut)

                    Image(systemName: "cursorarrow")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.primary)
                        .shadow(color: .white.opacity(0.6), radius: 1)
                        .position(x: w / 2 + 70 * (1 - eased) + 14, y: h - 18 - (h - 80) * eased)
                        .opacity(fadeOut * (1 - result))
                }
            }
        }
    }

    private func smooth(_ x: Double) -> Double {
        let c = min(1, max(0, x))
        return c * c * (3 - 2 * c)
    }

    private func fileIcon(big: Bool) -> some View {
        let size: CGFloat = big ? 42 : 28
        return ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(big ? AnyShapeStyle(Color.white) : AnyShapeStyle(Brand.ray))
                .frame(width: size * 0.8, height: size)
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
            Image(systemName: "film")
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(big ? Color.secondary : Color.white)
        }
    }
}
