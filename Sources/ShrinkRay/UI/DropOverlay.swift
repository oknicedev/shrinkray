import AppKit
import SwiftUI

// MARK: - Card model & view

@MainActor
final class DropCardModel: ObservableObject {
    @Published var armed = false
    /// Menu bar height on this screen (taller on notched Macs); the card sits below it.
    @Published var topInset: CGFloat = 24
    @Published var visible = false
    @Published var targeted = false
    @Published var summary = DropSummary()
    /// False when the drag is a file promise (Photos, Mail) we can't look inside yet.
    @Published var known = true
    @Published var choice: MultiDrop = .zip
    @Published var absorbed = false

    var isMulti: Bool { known && summary.isMulti }
}

struct DropCardView: View {
    @ObservedObject var model: DropCardModel
    static let cardHeight: CGFloat = 92

    var body: some View {
        VStack(spacing: 0) {
            // Hairline at the physical top edge while a file drag is in flight: "up here!"
            Brand.rayFull
                .frame(height: 3)
                .shadow(color: Brand.pink.opacity(0.6), radius: 5)
                .opacity(model.armed && !model.visible && Prefs.defaults.bool(forKey: "showEdgeHint") ? 0.85 : 0)
            card
                .padding(.top, model.topInset + 8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var card: some View {
        let width: CGFloat = model.isMulti ? 580 : 460
        return ZStack {
            Blur(material: .popover)
            if model.targeted {
                Halftone(spacing: 10, origin: .center, energy: 1, paused: !model.visible)
                    .opacity(0.22)
                    .transition(.opacity)
            }
            Group {
                if model.isMulti { multiContent } else { singleContent }
            }
            .padding(.horizontal, 18)
        }
        .frame(width: width, height: Self.cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(border)
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .shadow(color: Brand.pink.opacity(model.targeted ? 0.3 : 0), radius: 22)
        .scaleEffect(model.absorbed ? 0.85 : (model.targeted ? 1.02 : 1))
        .blur(radius: model.absorbed ? 5 : 0)
        .opacity(model.visible && !model.absorbed ? 1 : 0)
        .offset(y: model.visible ? 0 : -36)
        .animation(.spring(response: 0.32, dampingFraction: 0.74), value: model.visible)
        .animation(.spring(response: 0.26, dampingFraction: 0.65), value: model.targeted)
        .animation(.easeIn(duration: 0.2), value: model.absorbed)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: model.isMulti)
    }

    private var border: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !model.targeted || !model.visible)) { tl in
            let angle = Angle.degrees(tl.date.timeIntervalSinceReferenceDate * 160)
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    model.targeted
                        ? AnyShapeStyle(AngularGradient(colors: [Brand.pink, Brand.amber, Brand.teal, Brand.pink], center: .center, angle: angle))
                        : AnyShapeStyle(Color.primary.opacity(0.12)),
                    lineWidth: model.targeted ? 2 : 0.5)
        }
    }

    // MARK: Single

    private var singleContent: some View {
        HStack(spacing: 14) {
            RayGlyph(size: 44, active: model.targeted, paused: !model.visible)
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    if model.targeted {
                        GlitchText(text: "Let go!", size: 20, weight: .bold, offset: 1, jitter: 0.8)
                    } else {
                        Text("Drop to shrink").font(.system(size: 20, weight: .bold))
                    }
                }
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            kindChips
        }
    }

    private var subtitle: String {
        guard model.known else { return "From another app · saved to Downloads" }
        let s = model.summary
        guard s.count > 0 else { return "Drop anything here" }
        let settings = OptimizeSettings.current()
        let ffmpeg = ToolLocator.has(.ffmpeg)
        if s.kinds.count == 1, let kind = s.kinds.keys.first {
            return "\(s.description) · \(kind.plan(settings, ffmpeg: ffmpeg))"
        }
        return "\(s.description) · each optimized"
    }

    private var kindChips: some View {
        HStack(spacing: -6) {
            ForEach(Array((model.known ? model.summary.symbols : ["questionmark"]).prefix(3).enumerated()), id: \.offset) { i, symbol in
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(i == 0 ? Brand.pink : .secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(.regularMaterial))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                    .rotationEffect(.degrees(model.targeted ? Double(i * 8 - 8) : 0))
                    .offset(y: model.targeted ? CGFloat(-i * 2) : 0)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: model.targeted)
    }

    // MARK: Multi: zip or each

    private var multiContent: some View {
        HStack(spacing: 10) {
            half(.zip, symbol: "archivebox.fill", title: "Zip ’em",
                 detail: "\(model.summary.description) → one .zip")
            half(.each, symbol: "sparkles", title: "Shrink each",
                 detail: model.summary.folders > 0 ? "files one by one, folders zipped" : "one by one, side by side")
        }
        .padding(.vertical, 12)
    }

    private func half(_ choice: MultiDrop, symbol: String, title: String, detail: String) -> some View {
        let on = model.choice == choice
        let hot = on && model.targeted
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(on ? AnyShapeStyle(Brand.ray) : AnyShapeStyle(.secondary))
                .frame(width: 36, height: 36)
                .background(Circle().fill(.regularMaterial))
                .scaleEffect(hot ? 1.1 : 1)
                .rotationEffect(.degrees(hot ? -8 : 0))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(on ? .primary : .secondary)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(on ? .secondary : .tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(on ? Brand.pink.opacity(hot ? 0.16 : 0.09) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(on ? Brand.pink.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: on ? 1.2 : 0.5)
        )
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: model.choice)
    }
}

/// Lets drags fall through SwiftUI to the AppKit drop target behind it.
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Edge window

/// Full-size content of the edge window: the drop target, with the SwiftUI card on top.
final class EdgeContentView: NSView {
    let model: DropCardModel
    weak var edgeWindow: EdgeWindow?

    init(frame: NSRect, model: DropCardModel) {
        self.model = model
        super.init(frame: frame)
        let host = PassthroughHostingView(rootView: DropCardView(model: model))
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateChoice(_ sender: NSDraggingInfo) {
        guard model.isMulti else { return }
        let x = convert(sender.draggingLocation, from: nil).x
        let choice: MultiDrop = x < bounds.midX ? .zip : .each
        if model.choice != choice { model.choice = choice }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        model.targeted = true
        updateChoice(sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateChoice(sender)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { model.targeted = false }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        updateChoice(sender)
        let choice = model.choice
        let multi = model.isMulti
        let accepted = DropReceiver.receive(sender.draggingPasteboard) { urls, promised in
            JobCenter.shared.submit(urls, mode: multi ? choice : nil, promised: promised)
        }
        Log.write("drop accepted=\(accepted)")
        edgeWindow?.controller?.dropped()
        return accepted
    }
}

/// Reads dropped files: plain file URLs, or file promises (Photos, Mail, browsers),
/// which are first received into a private Incoming folder.
enum DropReceiver {
    static func fileURLs(_ pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    static var incoming: URL { Paths.appSupport.appendingPathComponent("Incoming", isDirectory: true) }

    /// Calls `deliver` on the main thread (later, for promises). Returns whether there was anything.
    @discardableResult
    static func receive(_ pasteboard: NSPasteboard, deliver: @escaping @MainActor ([URL], Bool) -> Void) -> Bool {
        let urls = fileURLs(pasteboard)
        if !urls.isEmpty {
            MainActor.assumeIsolated { deliver(urls, false) }
            return true
        }
        guard let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
              !receivers.isEmpty else { return false }

        let dest = incoming.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        let group = DispatchGroup()
        let lock = NSLock()
        var received: [URL] = []
        for r in receivers {
            let expected = max(1, r.fileTypes.count)
            for _ in 0..<expected { group.enter() }
            var calls = 0
            r.receivePromisedFiles(atDestination: dest, options: [:], operationQueue: queue) { url, error in
                lock.lock()
                calls += 1
                let over = calls > expected
                if error == nil { received.append(url) }
                lock.unlock()
                if !over { group.leave() }
            }
        }
        group.notify(queue: .main) {
            let files = received
            MainActor.assumeIsolated { if !files.isEmpty { deliver(files, true) } }
        }
        return true
    }

    /// Promised files are copies; clear out old ones.
    static func cleanIncoming() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: incoming, includingPropertiesForKeys: [.creationDateKey]) else { return }
        for item in items {
            let created = (try? item.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if Date().timeIntervalSince(created) > 24 * 3600 { try? fm.removeItem(at: item) }
        }
    }
}

/// A transparent, non-activating panel pinned to the top edge of one screen.
final class EdgeWindow: NSPanel {
    /// The whole band is droppable from the moment a drag starts; the card only fades in.
    /// Resizing the window around the reveal would re-shape the drop target under a
    /// stationary pointer, and AppKit only re-tests the destination when the pointer moves.
    /// Menu bar + card + a little margin.
    let armedHeight: CGFloat
    let menuBarHeight: CGFloat

    weak var controller: DropController?
    let screenFrame: CGRect
    let model = DropCardModel()

    static func menuBarHeight(of screen: NSScreen) -> CGFloat {
        let fromVisible = screen.frame.maxY - screen.visibleFrame.maxY   // 0 if the menu bar auto-hides
        return max(fromVisible, screen.safeAreaInsets.top, NSStatusBar.system.thickness, 24)
    }

    init(screen: NSScreen, controller: DropController) {
        screenFrame = screen.frame
        menuBarHeight = EdgeWindow.menuBarHeight(of: screen)
        armedHeight = menuBarHeight + 8 + DropCardView.cardHeight + 24
        self.controller = controller
        super.init(contentRect: EdgeWindow.frame(in: screen.frame, height: menuBarHeight + 8 + DropCardView.cardHeight + 24),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Above the menu bar and its status icons (only on screen during a drag).
        level = .screenSaver
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        model.topInset = menuBarHeight
        let view = EdgeContentView(frame: CGRect(origin: .zero, size: frame.size), model: model)
        view.edgeWindow = self
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    private static func frame(in s: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: s.minX, y: s.maxY - height, width: s.width, height: height)
    }

    func arm(summary: DropSummary, known: Bool) {
        setFrame(EdgeWindow.frame(in: screenFrame, height: armedHeight), display: false)
        model.summary = summary
        model.known = known
        model.choice = Prefs.multiDrop
        model.targeted = false
        model.absorbed = false
        model.visible = false
        model.armed = true
        ignoresMouseEvents = false
        orderFrontRegardless()
    }

    func disarm(animated: Bool) {
        ignoresMouseEvents = true
        model.armed = false
        model.targeted = false
        if animated && model.visible {
            model.absorbed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, !self.model.armed else { return }
                self.model.visible = false
                self.orderOut(nil)
            }
        } else {
            model.visible = false
            orderOut(nil)
        }
    }

    var isShowingCard: Bool { model.visible }
    func showCard() { if !model.visible { model.visible = true } }
    func collapse() { if model.visible { model.visible = false; model.targeted = false } }
}

// MARK: - Controller

/// Owns one EdgeWindow per screen and arms them only while a file drag is in flight.
///
/// The strip can't sit at the top edge permanently: a window above the menu bar that
/// accepted mouse events would swallow menu-bar clicks. So it stays `ignoresMouseEvents`
/// until a drag is detected, by watching the drag pasteboard's change count while the
/// mouse button is down (a global mouse-down monitor needs no special permission).
///
/// The card is revealed by pointer distance from the top, not by waiting for the drag
/// to hit the strip: hit-testing a thin strip races macOS' own drag-to-the-top gesture,
/// which opens Mission Control and steals the drag.
@MainActor
final class DropController {

    private var windows: [EdgeWindow] = []
    private var monitor: Any?
    private var pollTimer: Timer?
    private var lastChangeCount = NSPasteboard(name: .drag).changeCount
    private var isArmed = false

    func start() {
        rebuildWindows()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildWindows() }
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.beginWatching() }
        }
    }

    private func rebuildWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { EdgeWindow(screen: $0, controller: self) }
    }

    private func beginWatching() {
        guard pollTimer == nil, Prefs.edgeDropZone else { return }
        lastChangeCount = NSPasteboard(name: .drag).changeCount
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopWatching() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func poll() {
        if NSEvent.pressedMouseButtons & 1 == 0 {
            stopWatching()
            disarm(animated: false)
            return
        }
        if !isArmed {
            let pb = NSPasteboard(name: .drag)
            guard pb.changeCount != lastChangeCount else { return }
            lastChangeCount = pb.changeCount
            let urls = DropReceiver.fileURLs(pb)
            if !urls.isEmpty {
                arm(DropSummary(urls), known: true)
            } else if let types = pb.types, types.contains(where: { NSFilePromiseReceiver.readableDraggedTypes.contains($0.rawValue) }) {
                arm(DropSummary(), known: false)
            } else if pb.types?.isEmpty ?? true {
                arm(DropSummary(), known: false)   // a drag we can't see into; the drop validates
            } else {
                stopWatching()                       // text, a link, a tab: not ours
                return
            }
        }
        updateReveal()
    }

    private func updateReveal() {
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }),
              let window = windows.first(where: { $0.screenFrame == screen.frame }) else { return }
        let distance = screen.frame.maxY - point.y
        // Reveal while the pointer is in the menu bar or just under it; the card is
        // already open before the pointer reaches the Mission Control edge.
        if distance <= window.menuBarHeight + 40 {
            window.showCard()
            if window.model.isMulti {
                window.model.choice = point.x < screen.frame.midX ? .zip : .each
            }
        } else if distance > window.armedHeight + 40 {
            window.collapse()
        }
        for other in windows where other !== window { other.collapse() }
    }

    private func arm(_ summary: DropSummary, known: Bool) {
        isArmed = true
        windows.forEach { $0.arm(summary: summary, known: known) }
        Log.write("armed: \(summary.description)")
    }

    func dropped() {
        stopWatching()
        disarm(animated: true)
    }

    func disarm(animated: Bool) {
        guard isArmed else { return }
        isArmed = false
        windows.forEach { $0.disarm(animated: animated) }
    }

    /// `--demo`: show the card as it looks mid-drag.
    func demonstrate(_ urls: [URL]) {
        arm(DropSummary(urls), known: true)
        let w = windows.first(where: { $0.screen == NSScreen.main }) ?? windows.first
        w?.showCard()
    }
}
