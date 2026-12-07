import AppKit
import Combine
import SwiftUI

/// The live status card in the top-right corner while jobs run, and the
/// "OK, nice!" moment when they're done.
@MainActor
final class HUDController {
    private var panel: NSPanel?
    private var cancellables = Set<AnyCancellable>()
    private var hideWork: DispatchWorkItem?
    private let state = HUDState()

    /// The card itself; the panel adds `margin` all round so the shadow isn't clipped.
    static let cardWidth: CGFloat = 356
    static let margin: CGFloat = 28
    static var width: CGFloat { cardWidth + margin * 2 }
    static let maxRows = 5

    init() {
        let center = JobCenter.shared
        center.$jobs
            .receive(on: RunLoop.main)
            .sink { [weak self] jobs in self?.jobsChanged(jobs) }
            .store(in: &cancellables)
        center.$batchCompletions
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.batchDone() }
            .store(in: &cancellables)
        state.onHover = { [weak self] hovering in
            if hovering { self?.hideWork?.cancel() } else if !JobCenter.shared.isBusy { self?.scheduleHide(after: 2.5) }
        }
        state.onClose = { [weak self] in self?.hide() }
        // Keep the card up while the share menu is open; resume the countdown after.
        state.onShareEnded = { [weak self] in
            guard let self, !self.state.hovering, !JobCenter.shared.isBusy else { return }
            self.scheduleHide(after: 2.5)
        }
    }

    private func jobsChanged(_ jobs: [Job]) {
        guard !jobs.isEmpty else { hide(); return }
        hideWork?.cancel()
        state.celebrate = false
        show()
        resize(animated: true)
    }

    private func batchDone() {
        let jobs = JobCenter.shared.jobs
        state.celebrate = jobs.contains { $0.phase == .optimized }
        resize(animated: true)
        let anyFailure = jobs.contains { $0.phase == .failed }
        scheduleHide(after: anyFailure ? 9 : 5.5)
    }

    private func scheduleHide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.state.hovering, self.state.sharing == nil else { return }
            self.hide()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func height(for count: Int) -> CGFloat {
        let rows = min(count, Self.maxRows)
        let more: CGFloat = count > Self.maxRows ? 26 : 0
        return 56 + CGFloat(rows) * 52 + more + 6 + Self.margin * 2
    }

    private func targetFrame(height: CGFloat) -> CGRect {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let v = screen.visibleFrame
        // Card edge 12pt from the right and 10pt under the menu bar; the transparent
        // margin around it (shadow room) may overlap both, clicks pass through it.
        return CGRect(x: v.maxX - 12 - Self.cardWidth - Self.margin, y: v.maxY - 10 + Self.margin - height,
                      width: Self.width, height: height)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: CGRect(x: 0, y: 0, width: Self.width, height: 140),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false   // SwiftUI draws a softer one
        p.level = .statusBar
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: HUDView(center: JobCenter.shared, state: state))
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        panel = p
        return p
    }

    private func show() {
        let p = ensurePanel()
        guard !p.isVisible else { return }
        let frame = targetFrame(height: height(for: JobCenter.shared.jobs.count))
        p.setFrame(frame.offsetBy(dx: 0, dy: 14), display: false)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.1)
            p.animator().alphaValue = 1
            p.animator().setFrame(frame, display: true)
        }
    }

    private func resize(animated: Bool) {
        guard let p = panel, p.isVisible else { return }
        let frame = targetFrame(height: height(for: JobCenter.shared.jobs.count))
        guard frame != p.frame else { return }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                p.animator().setFrame(frame, display: true)
            }
        } else {
            p.setFrame(frame, display: true)
        }
    }

    func hide() {
        hideWork?.cancel()
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 0
            p.animator().setFrame(p.frame.offsetBy(dx: 0, dy: 10), display: true)
        }, completionHandler: {
            MainActor.assumeIsolated {
                p.orderOut(nil)
                JobCenter.shared.clear()
            }
        })
    }
}

@MainActor
final class HUDState: ObservableObject {
    @Published var celebrate = false
    @Published var hovering = false
    /// The file whose share menu is open, if any.
    @Published var sharing: URL?
    var onHover: ((Bool) -> Void)?
    var onShareEnded: (() -> Void)?
    var onClose: (() -> Void)?
}

struct HUDView: View {
    @ObservedObject var center: JobCenter
    @ObservedObject var state: HUDState

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .frame(height: 56)
            VStack(spacing: 2) {
                ForEach(center.jobs.prefix(HUDController.maxRows)) { job in
                    JobRow(job: job, state: state)
                }
                if center.jobs.count > HUDController.maxRows {
                    Text("+ \(center.jobs.count - HUDController.maxRows) more")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(height: 22)
                }
            }
            .padding(.horizontal, 6)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 6)
        .glass(corner: 16)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Brand.rayFull, lineWidth: 1.5)
                .opacity(state.celebrate ? 1 : 0)
        )
        .shadow(color: .black.opacity(0.2), radius: 16, y: 7)
        .padding(HUDController.margin)
        .onHover { h in state.hovering = h; state.onHover?(h) }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: center.jobs.count)
        .animation(.easeOut(duration: 0.3), value: state.celebrate)
    }

    private var header: some View {
        let busy = center.isBusy
        let jobs = center.jobs
        let done = jobs.filter(\.isFinished).count
        return HStack(spacing: 10) {
            RayGlyph(size: 28, active: busy)
            VStack(alignment: .leading, spacing: 1) {
                if state.celebrate && !busy {
                    GlitchText(text: "OK, nice!", size: 15, weight: .bold, offset: 1)
                        .transition(.scale(scale: 1.5).combined(with: .opacity))
                } else {
                    Text(busy ? headline(done: done, total: jobs.count) : "All done")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(subline(busy: busy))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            if center.batchSaved > 0 {
                SavingsBadge(percent: FileHelper.percentSaved(before: center.batchBefore, after: center.batchBefore - center.batchSaved),
                             big: state.celebrate && !busy)
            }
            if state.hovering {
                Button {
                    busy ? center.cancelAll() : state.onClose?()
                } label: {
                    Image(systemName: busy ? "stop.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(busy ? "Cancel all" : "Close")
                .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.55), value: state.celebrate)
    }

    private func headline(done: Int, total: Int) -> String {
        total == 1 ? "Shrinking…" : "Shrinking \(min(done + 1, total)) of \(total)…"
    }

    private func subline(busy: Bool) -> String {
        let saved = center.batchSaved
        if busy { return saved > 0 ? "\(FileHelper.format(saved)) saved so far" : "Hang tight…" }
        if saved > 0 { return "Saved \(FileHelper.format(saved))" }
        if center.jobs.contains(where: { $0.phase == .failed }) { return "Something needs a look" }
        return "Everything was already lean"
    }
}

struct SavingsBadge: View {
    let percent: Int
    var big = false
    @State private var appeared = false

    var body: some View {
        Text("−\(percent)%")
            .font(.system(size: big ? 14 : 11.5, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Color(hex: 0x3A2600))
            .padding(.horizontal, big ? 9 : 7)
            .padding(.vertical, big ? 4 : 2.5)
            .background(Capsule().fill(Brand.amber))
            .rotationEffect(.degrees(appeared ? -3 : -20))
            .scaleEffect(appeared ? 1 : 0.4)
            .onAppear {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.45)) { appeared = true }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.5), value: big)
    }
}

struct JobRow: View {
    @ObservedObject var job: Job
    @ObservedObject var state: HUDState
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                Text(job.output?.lastPathComponent ?? job.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if job.phase == .running || job.phase == .queued {
                    ProgressStripe(progress: job.progress, queued: job.phase == .queued)
                        .frame(height: 3)
                }
                Text(statusLine)
                    .font(.system(size: 11))
                    .foregroundStyle(job.phase == .failed ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            trailing
        }
        .padding(.horizontal, 8)
        .frame(height: 50)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.07 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { tap() }
        .help(helpText)
        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
    }

    private var icon: some View {
        Image(systemName: job.symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(job.phase == .optimized ? AnyShapeStyle(Brand.ray) : AnyShapeStyle(.secondary))
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    @ViewBuilder private var trailing: some View {
        switch job.phase {
        case .running:
            if hovering {
                Button { JobCenter.shared.cancel(job) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.secondary)
                }.buttonStyle(.plain)
            } else {
                Text("\(Int(job.progress * 100))%")
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        case .queued:
            Image(systemName: "clock").font(.system(size: 12)).foregroundStyle(.tertiary)
        case .optimized:
            if let out = job.output, hovering || state.sharing == out {
                HStack(spacing: 6) {
                    ShareButton(url: out, state: state)
                    Button { NSWorkspace.shared.activateFileViewerSelecting([out]) } label: {
                        Image(systemName: "magnifyingglass.circle.fill").font(.system(size: 16)).foregroundStyle(Brand.pink)
                    }
                    .buttonStyle(.plain)
                    .help("Show in Finder")
                }
            } else if job.after < job.before {
                SavingsBadge(percent: job.percent)
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(Brand.teal)
            }
        case .alreadyOptimal:
            Label("Lean", systemImage: "checkmark").font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.teal)
        case .failed:
            Image(systemName: job.neededTool != nil ? "arrow.down.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 14)).foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "minus.circle").font(.system(size: 14)).foregroundStyle(.tertiary)
        }
    }

    private var statusLine: String {
        switch job.phase {
        case .queued: return "Waiting its turn"
        case .running: return job.stage
        default: return job.detail
        }
    }

    private var helpText: String {
        switch job.phase {
        case .optimized: return "Click to show in Finder"
        case .failed: return job.neededTool != nil ? "Open Tools settings" : job.detail
        default: return job.detail
        }
    }

    private func tap() {
        if let out = job.output, job.isFinished {
            NSWorkspace.shared.activateFileViewerSelecting([out])
        } else if job.phase == .failed, job.neededTool != nil {
            AppDelegate.shared?.openSettings(tab: .tools)
        }
    }
}

/// Opens the system share menu (AirDrop, Messages, Mail…) for a finished file.
struct ShareButton: View {
    let url: URL
    let state: HUDState
    @State private var anchor = ShareAnchor()

    var body: some View {
        Button { anchor.share(url, state: state) } label: {
            Image(systemName: "square.and.arrow.up.circle.fill").font(.system(size: 16)).foregroundStyle(Brand.pink)
        }
        .buttonStyle(.plain)
        .help("Share")
        .background(ShareAnchorView(anchor: anchor))
    }
}

/// Holds the AppKit view the share menu points at, and hears when the menu closes.
@MainActor
final class ShareAnchor: NSObject, NSSharingServicePickerDelegate {
    weak var view: NSView?
    private weak var state: HUDState?
    private var keepAlive: ShareAnchor?   // the picker's delegate is weak

    func share(_ url: URL, state: HUDState) {
        guard let view else { return }
        self.state = state
        keepAlive = self
        state.sharing = url
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        MainActor.assumeIsolated {
            // A chosen service (AirDrop, Mail…) opens its own window: bring it forward,
            // since ShrinkTank lives in the menu bar and usually isn't the active app.
            if service != nil { NSApp.activate(ignoringOtherApps: true) }
            state?.sharing = nil
            state?.onShareEnded?()
            keepAlive = nil
        }
    }
}

struct ShareAnchorView: NSViewRepresentable {
    let anchor: ShareAnchor
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        anchor.view = v
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) { anchor.view = nsView }
}

/// Progress bar in the brand gradient with a travelling sheen.
struct ProgressStripe: View {
    var progress: Double
    var queued = false

    var body: some View {
        GeometryReader { geo in
            let w = max(3, geo.size.width * CGFloat(min(1, max(0, progress))))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(Brand.ray)
                    .frame(width: w)
                    .animation(.easeOut(duration: 0.25), value: progress)
                TimelineView(.animation(minimumInterval: 1 / 40, paused: queued)) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    let x = CGFloat((t * 0.7).truncatingRemainder(dividingBy: 1.4) - 0.2) * geo.size.width
                    LinearGradient(colors: [.clear, .white.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 36)
                        .offset(x: x)
                }
                .mask(alignment: .leading) { Capsule().frame(width: w) }
                .opacity(queued ? 0 : 1)
            }
        }
    }
}
