import AppKit
import Combine
import SwiftUI

enum SettingsTab: Int, CaseIterable, Identifiable {
    case basics, advanced, tools, about
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .basics: return "General"
        case .advanced: return "Advanced"
        case .tools: return "Tools"
        case .about: return "About"
        }
    }
    var symbol: String {
        switch self {
        case .basics: return "gearshape"
        case .advanced: return "slider.horizontal.3"
        case .tools: return "wrench.and.screwdriver"
        case .about: return "info.circle"
        }
    }
}

/// A standard Mac settings window: toolbar tabs, grouped forms.
@MainActor
final class SettingsWindowController: NSWindowController {
    private let tabs = NSTabViewController()
    private var updateObserver: AnyCancellable?
    static let paneSize = NSSize(width: 560, height: 600)

    init() {
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = [.crossfade, .allowUserInteraction]
        for tab in SettingsTab.allCases {
            let host: NSViewController
            switch tab {
            case .basics: host = NSHostingController(rootView: AnyView(BasicsPane().paneFrame()))
            case .advanced: host = NSHostingController(rootView: AnyView(AdvancedPane().paneFrame()))
            case .tools: host = NSHostingController(rootView: AnyView(ToolsPane().paneFrame()))
            case .about: host = NSHostingController(rootView: AnyView(AboutPane().paneFrame()))
            }
            // Explicit size: otherwise the window is sized before SwiftUI lays out and
            // clips the form's margins and its first section under the toolbar.
            host.title = tab.title
            if let h = host as? NSHostingController<AnyView> { h.sizingOptions = [] }
            host.view.frame = NSRect(origin: .zero, size: Self.paneSize)
            host.preferredContentSize = Self.paneSize
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }
        tabs.canPropagateSelectedChildViewControllerTitle = true
        let window = NSWindow(contentViewController: tabs)
        window.setContentSize(Self.paneSize)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
        updateObserver = Updater.shared.$available
            .receive(on: RunLoop.main)
            .sink { [weak self] update in self?.badgeGeneralTab(update != nil) }
    }

    private func badgeGeneralTab(_ on: Bool) {
        guard let item = tabs.tabViewItems.first,
              let base = NSImage(systemSymbolName: SettingsTab.basics.symbol, accessibilityDescription: "General") else { return }
        item.image = on ? StatusItemController.withDot(base) : base
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func select(_ tab: SettingsTab) {
        tabs.selectedTabViewItemIndex = tab.rawValue
        window?.title = tab.title
    }
}

extension View {
    fileprivate func paneFrame() -> some View {
        frame(width: 560, height: 600)
    }
}

// MARK: - Building blocks

/// A label with a secondary explanation underneath, for form rows.
struct RowLabel: View {
    let title: String
    var detail: String?
    init(_ title: String, _ detail: String? = nil) { self.title = title; self.detail = detail }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

@propertyWrapper
struct EnumStorage<T: RawRepresentable & Hashable>: DynamicProperty where T.RawValue == String {
    @AppStorage private var raw: String
    private let fallback: T

    init(_ key: String, _ fallback: T) {
        _raw = AppStorage(wrappedValue: fallback.rawValue, key)
        self.fallback = fallback
    }

    var wrappedValue: T {
        get { T(rawValue: raw) ?? fallback }
        nonmutating set { raw = newValue.rawValue }
    }

    var projectedValue: Binding<T> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

struct IntOption: Hashable, Identifiable {
    let value: Int
    let label: String
    var id: Int { value }
}

// MARK: - General

struct BasicsPane: View {
    @EnumStorage(Prefs.Key.videoQuality, VideoQuality.balanced) var quality
    @EnumStorage(Prefs.Key.imageMode, ImageMode.lossless) var imageMode
    @EnumStorage(Prefs.Key.saveMode, SaveMode.alongside) var saveMode
    @EnumStorage(Prefs.Key.multiDrop, MultiDrop.zip) var multiDrop
    @AppStorage(Prefs.Key.playSound) var playSound = true
    @AppStorage(Prefs.Key.showMenuBarIcon) var menuBar = true
    @AppStorage(Prefs.Key.edgeDropZone) var edgeZone = true
    @AppStorage(Prefs.Key.revealSingle) var reveal = false
    @State private var loginItem = LoginItem.isEnabled
    @ObservedObject var tools = ToolManager.shared

    var body: some View {
        Form {
            UpdateBanner()
            Section {
                Picker("Quality", selection: $quality) {
                    ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(quality.blurb).font(.callout).foregroundStyle(.secondary)
                if !tools.state(.ffmpeg).isInstalled {
                    HStack {
                        Label("Get ffmpeg for about 30% smaller videos at the same quality.", systemImage: "sparkles")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Show Tools") { AppDelegate.shared?.openSettings(tab: .tools) }
                            .controlSize(.small)
                    }
                }
            } header: { Text("Video") }

            Section {
                Picker("Mode", selection: $imageMode) {
                    ForEach(ImageMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(imageMode.blurb).font(.callout).foregroundStyle(.secondary)
            } header: { Text("Images") }

            Section {
                Picker(selection: $saveMode) {
                    ForEach(SaveMode.allCases) { Text($0.title).tag($0) }
                } label: { RowLabel("Save results", saveMode.blurb) }
                Picker(selection: $multiDrop) {
                    ForEach(MultiDrop.allCases) { Text($0.title).tag($0) }
                } label: {
                    RowLabel("When dropping several files", "The drop card offers both: left half zips, right half shrinks each.")
                }
                Toggle(isOn: $reveal) { RowLabel("Reveal results in Finder", "Zips are always revealed.") }
            } header: { Text("Results") }

            Section {
                Toggle("Start at login", isOn: $loginItem)
                    .onChange(of: loginItem) { _, on in LoginItem.setEnabled(on) }
                Toggle(isOn: $edgeZone) {
                    RowLabel("Catch drops at the top of the screen", "Drag files toward the top edge and a drop card slides out.")
                }
                Toggle(isOn: $menuBar) {
                    RowLabel("Show in menu bar", "If hidden, open ShrinkRay from Applications to get back here.")
                }
                Toggle("Play a sound when done", isOn: $playSound)
            } header: { Text("General") }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Advanced

struct AdvancedPane: View {
    @EnumStorage(Prefs.Key.videoEngine, VideoEngine.auto) var engine
    @EnumStorage(Prefs.Key.videoCodec, VideoCodec.h264) var codec
    @AppStorage(Prefs.Key.videoMaxEdge) var maxEdge = -1
    @AppStorage(Prefs.Key.videoFPSCap) var fpsCap = 60
    @AppStorage(Prefs.Key.videoCRFOverride) var crf = 0
    @AppStorage(Prefs.Key.hdrToSDR) var hdrToSDR = true
    @AppStorage(Prefs.Key.stripMetadata) var strip = true
    @AppStorage(Prefs.Key.pngMaxEffort) var maxEffort = false
    @AppStorage(Prefs.Key.lossyQuality) var lossyQuality = 82
    @AppStorage(Prefs.Key.imageMaxEdge) var imageMaxEdge = 0
    @AppStorage(Prefs.Key.heicToJPEG) var heicToJPEG = false
    @AppStorage(Prefs.Key.gifToMP4) var gifToMP4 = false
    @EnumStorage(Prefs.Key.pdfMode, PDFMode.lossless) var pdfMode
    @EnumStorage(Prefs.Key.audioMode, AudioMode.aac) var audioMode
    @AppStorage(Prefs.Key.optimizeOffice) var office = true
    @EnumStorage(Prefs.Key.archiveContents, ArchiveContents.lossless) var archive
    @ObservedObject var tools = ToolManager.shared

    private let edges = [IntOption(value: -1, label: "Follow quality"), IntOption(value: 0, label: "Original"),
                         IntOption(value: 3840, label: "4K"), IntOption(value: 2560, label: "1440p"),
                         IntOption(value: 1920, label: "1080p"), IntOption(value: 1280, label: "720p")]
    private let fps = [IntOption(value: 0, label: "Original"), IntOption(value: 60, label: "60 fps"), IntOption(value: 30, label: "30 fps")]
    private let imageEdges = [IntOption(value: 0, label: "Never"), IntOption(value: 4096, label: "Over 4096 px"),
                              IntOption(value: 2560, label: "Over 2560 px"), IntOption(value: 1920, label: "Over 1920 px"),
                              IntOption(value: 1280, label: "Over 1280 px")]

    var body: some View {
        Form {
            Section("Video") {
                Picker("Encoder", selection: $engine) { ForEach(VideoEngine.allCases) { Text($0.title).tag($0) } }
                Picker("Codec", selection: $codec) { ForEach(VideoCodec.allCases) { Text($0.title).tag($0) } }
                Picker("Max resolution", selection: intBinding($maxEdge, edges)) { ForEach(edges) { Text($0.label).tag($0) } }
                Picker("Frame rate", selection: intBinding($fpsCap, fps)) { ForEach(fps) { Text($0.label).tag($0) } }
                Toggle(isOn: Binding(get: { crf > 0 }, set: { crf = $0 ? 22 : 0 })) {
                    RowLabel("Custom quality (CRF)", "Lower is better and bigger. 18 is visually lossless, 23 great, 28 small.")
                }
                if crf > 0 {
                    LabeledContent("CRF \(crf)") {
                        Slider(value: Binding(get: { Double(crf) }, set: { crf = Int($0) }), in: 14...34, step: 1) {
                            EmptyView()
                        } minimumValueLabel: { Text("Better").font(.caption) } maximumValueLabel: { Text("Smaller").font(.caption) }
                    }
                }
                Toggle(isOn: $hdrToSDR) {
                    RowLabel("Convert HDR to SDR", "iPhone HDR looks washed out in most apps. Tone mapping fixes it.")
                }
            }

            Section("Images") {
                Toggle(isOn: $strip) {
                    RowLabel("Remove private metadata", "Location, camera and editing info. Color profiles and rotation are kept.")
                }
                Toggle(isOn: $maxEffort) { RowLabel("Maximum PNG effort (Zopfli)", "A few percent smaller, much slower.") }
                LabeledContent("“Smaller” quality: \(lossyQuality)") {
                    Slider(value: Binding(get: { Double(lossyQuality) }, set: { lossyQuality = Int($0) }), in: 50...95, step: 1)
                }
                Picker("Downscale images", selection: intBinding($imageMaxEdge, imageEdges)) {
                    ForEach(imageEdges) { Text($0.label).tag($0) }
                }
                Toggle(isOn: $heicToJPEG) { RowLabel("Convert HEIC to JPEG", "For sending iPhone photos to Windows and Android.") }
                Toggle(isOn: $gifToMP4) {
                    RowLabel("Convert GIFs to MP4", tools.state(.ffmpeg).isInstalled ? "Usually 90% smaller, still loops." : "Needs ffmpeg (see Tools).")
                }
            }

            Section("Documents & Audio") {
                Picker("PDFs", selection: $pdfMode) { ForEach(PDFMode.allCases) { Text($0.title).tag($0) } }
                if pdfMode != .lossless && !tools.state(.ghostscript).isInstalled {
                    LabeledContent {
                        ToolActionButton(tool: .ghostscript)
                    } label: {
                        RowLabel("Needs Ghostscript", "About 110 MB.")
                    }
                }
                Toggle(isOn: $office) {
                    RowLabel("Optimize Word, PowerPoint, Excel & EPUB", "Squeezes the images inside. Text and layout are untouched.")
                }
                Picker("WAV & AIFF", selection: $audioMode) { ForEach(AudioMode.allCases) { Text($0.title).tag($0) } }
            }

            Section {
                Picker("Files inside zips", selection: $archive) { ForEach(ArchiveContents.allCases) { Text($0.title).tag($0) } }
            } header: { Text("Zips") } footer: {
                Text("Always left out: .DS_Store, __MACOSX and other Mac clutter.").font(.callout).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Spacer()
                    Button("Restore Defaults") {
                        for key in [Prefs.Key.videoQuality, Prefs.Key.videoEngine, Prefs.Key.videoCodec, Prefs.Key.videoMaxEdge,
                                    Prefs.Key.videoFPSCap, Prefs.Key.videoCRFOverride, Prefs.Key.hdrToSDR, Prefs.Key.imageMode,
                                    Prefs.Key.lossyQuality, Prefs.Key.imageMaxEdge, Prefs.Key.stripMetadata, Prefs.Key.pngMaxEffort,
                                    Prefs.Key.heicToJPEG, Prefs.Key.gifToMP4, Prefs.Key.pdfMode, Prefs.Key.audioMode,
                                    Prefs.Key.optimizeOffice, Prefs.Key.archiveContents, Prefs.Key.saveMode, Prefs.Key.multiDrop] {
                            Prefs.defaults.removeObject(forKey: key)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func intBinding(_ value: Binding<Int>, _ options: [IntOption]) -> Binding<IntOption> {
        Binding(get: { options.first { $0.value == value.wrappedValue } ?? options[0] },
                set: { value.wrappedValue = $0.value })
    }
}

// MARK: - Tools

struct ToolsPane: View {
    @ObservedObject var tools = ToolManager.shared

    var body: some View {
        Form {
            Section {
                ffmpegRow
            } header: { Text("Video") } footer: {
                Text("A single ≈90 MB download, kept in ShrinkRay’s own folder. Remove it any time.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                ForEach(ToolSpec.all.filter(\.automatic), id: \.id) { spec in ToolRow(spec: spec) }
            } header: { Text("Installed automatically") } footer: {
                Text(tools.hasBrew
                     ? "Small open-source tools, installed with Homebrew. Ones you already have are used as they are."
                     : "These install through Homebrew, which isn’t on this Mac. oxipng installs without it.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !tools.hasBrew {
                Section {
                    Link("Get Homebrew at brew.sh", destination: URL(string: "https://brew.sh")!)
                }
            }
            Section("Optional") {
                ToolRow(spec: ToolSpec.spec(.ghostscript))
            }
        }
        .formStyle(.grouped)
        .onAppear { tools.refresh() }
    }

    private var ffmpegRow: some View {
        let state = tools.state(.ffmpeg)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "film.stack")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Brand.ray)
                    .frame(width: 32)
                RowLabel(state.isInstalled ? "ffmpeg is installed" : "Get ffmpeg",
                         state.isInstalled
                            ? "x264/x265 compression, plus MKV, WebM, AVI and GIF → MP4."
                            : "About 30% smaller videos at the same quality, and it opens MKV, WebM and AVI.")
                Spacer()
                ToolActionButton(tool: .ffmpeg)
            }
            if case .installing(let note, let p) = state {
                ProgressView(value: p ?? 0) { EmptyView() } currentValueLabel: { Text(note).font(.caption) }
            }
        }
    }
}

struct ToolRow: View {
    let spec: ToolSpec
    @ObservedObject var tools = ToolManager.shared

    var body: some View {
        let state = tools.state(spec.id)
        LabeledContent {
            ToolActionButton(tool: spec.id)
        } label: {
            HStack(spacing: 8) {
                Circle().fill(color(state)).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(spec.name)
                        Text(spec.size).font(.caption).foregroundStyle(.tertiary)
                    }
                    Text(subtitle(state)).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }

    private func color(_ s: ToolState) -> Color {
        switch s {
        case .installed: return .green
        case .installing: return .orange
        case .failed: return .red
        case .missing: return .secondary.opacity(0.4)
        }
    }

    private func subtitle(_ s: ToolState) -> String {
        switch s {
        case .installed(let path): return "\(spec.purpose) · \(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))"
        case .installing(let note, _): return note
        case .failed(let why): return "\(spec.purpose) · \(why)"
        case .missing: return spec.purpose
        }
    }
}

struct ToolActionButton: View {
    let tool: ToolID
    @ObservedObject var tools = ToolManager.shared

    var body: some View {
        let state = tools.state(tool)
        switch state {
        case .installed:
            if tools.isOwned(tool) {
                Button("Remove") { tools.uninstallOwned(tool) }
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .installing:
            ProgressView().controlSize(.small)
        case .missing, .failed:
            if tools.canInstall(tool) {
                Button(state == .missing ? "Install" : "Retry") { Task { await tools.install([tool]) } }
                    .buttonStyle(.borderedProminent)
            } else {
                Text("Needs Homebrew").font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - About

struct AboutPane: View {
    @AppStorage(Prefs.Key.totalSaved) private var totalSaved: Double = 0
    @AppStorage(Prefs.Key.totalFiles) private var totalFiles: Int = 0

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            AppIcon(size: 112)
            GlitchText(text: "ShrinkRay", size: 30, weight: .bold, offset: 1.5, jitter: 0.25)
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                .foregroundStyle(.secondary)
            HStack(spacing: 36) {
                stat(FileHelper.format(Int64(totalSaved)), "saved")
                stat("\(totalFiles)", "files shrunk")
            }
            .padding(.vertical, 8)
            HStack(spacing: 10) {
                Button("oknice.dev") { NSWorkspace.shared.open(URL(string: "https://oknice.dev")!) }
                Button("Replay the Intro") { AppDelegate.shared?.showOnboarding() }
            }
            UpdateStatusRow().padding(.top, 4)
            Spacer()
            Text("Made with love by OK, nice! · Low drama, high five.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(Brand.ray)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Login item

/// Launch at login via a plain LaunchAgent: no signing identity needed, and it
/// restarts the app if it ever crashes.
enum LoginItem {
    static let label = "dev.oknice.shrinkray"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    static func setEnabled(_ enabled: Bool) {
        if enabled {
            let executable = Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executable],
                "RunAtLoad": true,
                "KeepAlive": ["SuccessfulExit": false],
                "ProcessType": "Interactive",
            ]
            try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else { return }
            try? data.write(to: plistURL)
            // Registered for next login only: bootstrapping now would start a second copy.
        } else {
            // No `launchctl bootout`: if launchd started us, that would quit the app right now.
            try? FileManager.default.removeItem(at: plistURL)
        }
    }
}
