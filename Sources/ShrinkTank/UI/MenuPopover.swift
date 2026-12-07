import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// What you see when you click the menu bar icon: a drop well, your all-time
/// savings, and recent results.
struct MenuPopoverView: View {
    @ObservedObject var center = JobCenter.shared
    @ObservedObject var updater = Updater.shared
    @AppStorage(Prefs.Key.totalSaved) private var totalSaved: Double = 0
    @AppStorage(Prefs.Key.totalFiles) private var totalFiles: Int = 0
    @State private var dropTargeted = false
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RayGlyph(size: 20, active: center.isBusy)
                Text("ShrinkTank").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { close(); AppDelegate.shared?.openSettings() } label: {
                    Image(systemName: "gearshape")
                        .overlay(alignment: .topTrailing) {
                            if updater.available != nil { UpdateDot(size: 7).offset(x: 3, y: -3) }
                        }
                }
                .buttonStyle(.borderless)
                .help("Settings…")
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(.borderless)
                .help("Quit ShrinkTank")
            }
            .font(.system(size: 13))

            if let update = updater.available {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Version \(update.version) is available").font(.system(size: 12, weight: .semibold))
                        Button("What’s New") { NSWorkspace.shared.open(update.notesURL) }
                            .buttonStyle(.link).font(.system(size: 11))
                    }
                    Spacer()
                    UpdateActionButton(update: update).controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.1)))
            }

            dropWell

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(FileHelper.format(Int64(totalSaved)))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.ray)
                    .contentTransition(.numericText())
                Text("saved across \(totalFiles) file\(totalFiles == 1 ? "" : "s")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if !center.history.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Recent").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear") { center.clearHistory() }
                            .buttonStyle(.borderless).font(.system(size: 11))
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)
                    ForEach(center.history.prefix(5)) { entry in
                        HistoryRow(entry: entry) { close() }
                    }
                }
            } else {
                Text("Tip: drag files toward the very top of your screen. ShrinkTank slides out to catch them.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var dropWell: some View {
        Button(action: choose) {
            VStack(spacing: 5) {
                Image(systemName: dropTargeted ? "arrow.down.circle.fill" : "arrow.down.circle")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Brand.ray)
                    .scaleEffect(dropTargeted ? 1.15 : 1)
                Text(dropTargeted ? "Let go!" : "Drop files or click to choose")
                    .font(.system(size: 13, weight: .medium))
                Text("Several files → one zip · hold ⌥ for each")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 96)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(dropTargeted ? Brand.pink.opacity(0.1) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(dropTargeted ? AnyShapeStyle(Brand.pink) : AnyShapeStyle(Color.secondary.opacity(0.4)),
                                  style: StrokeStyle(lineWidth: dropTargeted ? 1.5 : 1, dash: dropTargeted ? [] : [5, 4]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted.animation(.spring(response: 0.25, dampingFraction: 0.6))) { providers in
            let each = NSEvent.modifierFlags.contains(.option)
            loadURLs(providers) { urls in
                JobCenter.shared.submit(urls, mode: each ? .each : nil)
            }
            return true
        }
    }

    private func choose() {
        close()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Shrink"
        panel.message = "Pick files or folders. Several are zipped; hold ⌥ while clicking Shrink to optimize each."
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            let each = NSEvent.modifierFlags.contains(.option)
            JobCenter.shared.submit(panel.urls, mode: each ? .each : nil)
        }
    }
}

func loadURLs(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
    let group = DispatchGroup()
    let lock = NSLock()
    var urls: [URL] = []
    for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            if let url { lock.lock(); urls.append(url); lock.unlock() }
            group.leave()
        }
    }
    group.notify(queue: .main) {
        let result = urls
        MainActor.assumeIsolated { completion(result) }
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    var onOpen: () -> Void
    @State private var hovering = false
    /// Looked up when the popover opens, so a moved or renamed file is still found.
    @State private var location: URL?
    @State private var looked = false

    private var gone: Bool { looked && location == nil }

    var body: some View {
        // A real button, not a tap gesture: it takes the first click even while
        // ShrinkTank isn't the active app.
        Button {
            guard let url = entry.currentURL else { location = nil; return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            onOpen()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: entry.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(location?.lastPathComponent ?? entry.name)
                    .font(.system(size: 12.5))
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                if gone {
                    Text("Moved or deleted")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                } else if entry.after < entry.before {
                    Text("−\(FileHelper.percentSaved(before: entry.before, after: entry.after))%")
                        .font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Brand.pink)
                }
            }
            .opacity(gone ? 0.5 : 1)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(hovering && !gone ? Color.accentColor.opacity(0.15) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(gone)
        .onHover { hovering = $0 }
        .onAppear { location = entry.currentURL; looked = true }
        .help(gone ? "No longer at \(entry.path)" : (location?.path ?? entry.path))
    }
}

// MARK: - Status item

/// The menu bar icon. Click for the popover; drop files straight onto it, too.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var updateObserver: AnyCancellable?

    func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.icon
        item.button?.target = self
        item.button?.action = #selector(toggle)
        if let button = item.button {
            let target = StatusDropView(frame: button.bounds)
            target.autoresizingMask = [.width, .height]
            button.addSubview(target)
        }
        self.item = item
        updateObserver = Updater.shared.$available
            .receive(on: RunLoop.main)
            .sink { [weak self] update in self?.item?.button?.image = update == nil ? Self.icon : Self.iconWithDot }
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    func remove() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        updateObserver = nil
    }

    /// The glyph plus a red dot. Not a template (the dot must stay red), so the glyph
    /// is drawn in the menu bar's text color for the current appearance.
    static var iconWithDot: NSImage {
        withDot(icon, tintGlyph: true)
    }

    static func withDot(_ base: NSImage, tintGlyph: Bool = true) -> NSImage {
        let size = base.size
        let image = NSImage(size: size, flipped: false) { rect in
            let glyph = base.copy() as! NSImage
            glyph.isTemplate = false
            glyph.draw(in: rect)
            if tintGlyph {
                NSColor.labelColor.set()
                rect.fill(using: .sourceAtop)
            }
            // Punch a ring so the dot reads on any background, then the dot.
            let d = max(6, size.width * 0.42)
            let dot = NSRect(x: rect.maxX - d, y: rect.maxY - d, width: d, height: d)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    @objc private func toggle() {
        guard let button = item?.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        let host = NSHostingController(rootView: MenuPopoverView(close: { [weak self] in self?.popover.performClose(nil) }))
        // Size the popover from SwiftUI's real layout; otherwise it guesses too short and
        // the header slides under the popover's top edge.
        host.sizingOptions = [.preferredContentSize]
        host.view.layoutSubtreeIfNeeded()
        popover.contentSize = host.view.fittingSize
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// A template glyph: the Tunnel mark. Frames step down in size and drift toward the
    /// top right, fading in as they go, ending in a solid core.
    static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            // (x, y, side, corner, alpha), y down
            let frames: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (1, 1, 16, 4.2, 0.5), (4.3, 3.1, 10.8, 3, 0.75), (7.4, 5, 6.2, 1.9, 1),
            ]
            for f in frames {
                NSColor.black.withAlphaComponent(f.4).setStroke()
                let p = NSBezierPath(roundedRect: NSRect(x: f.0, y: f.1, width: f.2, height: f.2), xRadius: f.3, yRadius: f.3)
                p.lineWidth = 1.3
                p.stroke()
            }
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 9.4, y: 6.9, width: 2.6, height: 2.6), xRadius: 0.7, yRadius: 0.7).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// Sits on the status item button: accepts file drops, passes clicks through.
final class StatusDropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the button

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        superview?.layer?.backgroundColor = Brand.nsPink.withAlphaComponent(0.35).cgColor
        superview?.layer?.cornerRadius = 4
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { superview?.layer?.backgroundColor = nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        superview?.layer?.backgroundColor = nil
        let each = NSEvent.modifierFlags.contains(.option)
        return DropReceiver.receive(sender.draggingPasteboard) { urls, promised in
            JobCenter.shared.submit(urls, mode: each ? .each : nil, promised: promised)
        }
    }
}
