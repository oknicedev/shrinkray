import Foundation

// MARK: - Choices

enum VideoQuality: String, CaseIterable, Identifiable {
    case compact, balanced, pristine
    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return "Compact"
        case .balanced: return "Balanced"
        case .pristine: return "Pristine"
        }
    }

    var blurb: String {
        switch self {
        case .compact: return "Smallest files. Caps at 1080p — perfect for chat and email."
        case .balanced: return "Looks like the original at a fraction of the size. Keeps resolution up to 4K."
        case .pristine: return "Visually lossless. Original resolution, only waste removed."
        }
    }

    /// x264 CRF. x265 uses this + 5 for roughly the same look.
    var crf: Int {
        switch self {
        case .compact: return 26
        case .balanced: return 22
        case .pristine: return 18
        }
    }

    /// Longest edge cap in pixels; 0 = keep.
    var maxLongEdge: Int {
        switch self {
        case .compact: return 1920
        case .balanced: return 3840
        case .pristine: return 0
        }
    }

    /// Apple-encoder fallback: bitrate = w * h * fps * bpp.
    var bitsPerPixel: Double {
        switch self {
        case .compact: return 0.07
        case .balanced: return 0.10
        case .pristine: return 0.16
        }
    }

    var audioBitrate: Int {
        switch self {
        case .compact: return 128_000
        case .balanced: return 160_000
        case .pristine: return 256_000
        }
    }
}

enum VideoEngine: String, CaseIterable, Identifiable {
    case auto, ffmpeg, apple
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Automatic"
        case .ffmpeg: return "ffmpeg (best compression)"
        case .apple: return "Apple hardware (fastest)"
        }
    }
}

enum VideoCodec: String, CaseIterable, Identifiable {
    case h264, hevc
    var id: String { rawValue }
    var title: String { self == .h264 ? "H.264 — plays everywhere" : "HEVC — ~40% smaller, newer devices" }
    var short: String { self == .h264 ? "H.264" : "HEVC" }
}

enum ImageMode: String, CaseIterable, Identifiable {
    case lossless, smaller
    var id: String { rawValue }
    var title: String { self == .lossless ? "Lossless" : "Smaller" }
    var blurb: String {
        self == .lossless
            ? "Every pixel stays identical. Only wasted bytes go."
            : "Tiny, near-invisible quality trade for much smaller files."
    }
}

enum SaveMode: String, CaseIterable, Identifiable {
    case alongside, replace
    var id: String { rawValue }
    var title: String { self == .alongside ? "Next to the original" : "Replace the original" }
    var blurb: String {
        self == .alongside
            ? "photo.png → photo (optimized).png. Your original is never touched."
            : "The original goes to the Trash, so you can always get it back."
    }
}

enum MultiDrop: String, CaseIterable, Identifiable {
    case zip, each
    var id: String { rawValue }
    var title: String { self == .zip ? "Zip them" : "Shrink each" }
}

enum PDFMode: String, CaseIterable, Identifiable {
    case lossless, ebook, screen
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lossless: return "Lossless — restructure only"
        case .ebook: return "Smaller — images at 150 dpi"
        case .screen: return "Smallest — images at 72 dpi"
        }
    }
}

enum AudioMode: String, CaseIterable, Identifiable {
    case aac, alac, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .aac: return "AAC 256 kbps — transparent, ~80% smaller"
        case .alac: return "Apple Lossless — bit-perfect, ~45% smaller"
        case .off: return "Leave WAV/AIFF alone"
        }
    }
}

enum ArchiveContents: String, CaseIterable, Identifiable {
    case off, lossless, everything
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Pack files exactly as they are"
        case .lossless: return "Optimize images, PDFs & docs losslessly"
        case .everything: return "Optimize everything, videos too"
        }
    }
}

// MARK: - Storage

enum Prefs {
    static let defaults = UserDefaults.standard

    enum Key {
        static let videoQuality = "videoQuality"
        static let videoEngine = "videoEngine"
        static let videoCodec = "videoCodec"
        static let videoMaxEdge = "videoMaxEdge"        // -1 = follow quality, 0 = keep, else px
        static let videoFPSCap = "videoFPSCap"          // 0 = keep
        static let videoCRFOverride = "videoCRFOverride" // 0 = follow quality
        static let hdrToSDR = "hdrToSDR"
        static let imageMode = "imageMode"
        static let lossyQuality = "lossyQuality"         // 50...95
        static let imageMaxEdge = "imageMaxEdge"         // 0 = keep
        static let stripMetadata = "stripMetadata"
        static let pngMaxEffort = "pngMaxEffort"
        static let heicToJPEG = "heicToJPEG"
        static let gifToMP4 = "gifToMP4"
        static let pdfMode = "pdfMode"
        static let audioMode = "audioMode"
        static let optimizeOffice = "optimizeOffice"
        static let archiveContents = "archiveContents"
        static let saveMode = "saveMode"
        static let revealSingle = "revealSingle"
        static let playSound = "playSound"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let edgeDropZone = "edgeDropZone"
        static let onboarded = "onboarded"
        static let autoInstallDone = "autoInstallDone"
        static let totalSaved = "totalSaved"
        static let totalFiles = "totalFiles"
        static let history = "history"
    }

    static func register() {
        defaults.register(defaults: [
            Key.videoQuality: VideoQuality.balanced.rawValue,
            Key.videoEngine: VideoEngine.auto.rawValue,
            Key.videoCodec: VideoCodec.h264.rawValue,
            Key.videoMaxEdge: -1,
            Key.videoFPSCap: 60,
            Key.videoCRFOverride: 0,
            Key.hdrToSDR: true,
            Key.imageMode: ImageMode.lossless.rawValue,
            Key.lossyQuality: 82,
            Key.imageMaxEdge: 0,
            Key.stripMetadata: true,
            Key.pngMaxEffort: false,
            Key.heicToJPEG: false,
            Key.gifToMP4: false,
            Key.pdfMode: PDFMode.lossless.rawValue,
            Key.audioMode: AudioMode.aac.rawValue,
            Key.optimizeOffice: true,
            Key.archiveContents: ArchiveContents.lossless.rawValue,
            Key.saveMode: SaveMode.alongside.rawValue,
            Key.revealSingle: false,
            Key.playSound: true,
            Key.showMenuBarIcon: true,
            Key.edgeDropZone: true,
            "showEdgeHint": true,
            "debugLog": false,
        ])
    }

    static func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        T(rawValue: defaults.string(forKey: key) ?? "") ?? fallback
    }

    static var playSound: Bool { defaults.bool(forKey: Key.playSound) }
    static var revealSingle: Bool { defaults.bool(forKey: Key.revealSingle) }
    static var showMenuBarIcon: Bool { defaults.bool(forKey: Key.showMenuBarIcon) }
    static var edgeDropZone: Bool { defaults.bool(forKey: Key.edgeDropZone) }
    static var saveMode: SaveMode { value(Key.saveMode, .alongside) }

    static func addStats(saved: Int64, files: Int) {
        if saved > 0 { defaults.set(defaults.double(forKey: Key.totalSaved) + Double(saved), forKey: Key.totalSaved) }
        defaults.set(defaults.integer(forKey: Key.totalFiles) + files, forKey: Key.totalFiles)
    }
}

/// An immutable snapshot of every knob an optimizer reads, taken when a job starts,
/// so changing a setting mid-batch never produces a half-and-half result.
struct OptimizeSettings {
    var videoQuality: VideoQuality
    var videoEngine: VideoEngine
    var videoCodec: VideoCodec
    var videoMaxEdge: Int
    var videoFPSCap: Double
    var crf: Int
    var hdrToSDR: Bool
    var imageMode: ImageMode
    var lossyQuality: Int
    var imageMaxEdge: Int
    var stripMetadata: Bool
    var pngMaxEffort: Bool
    var heicToJPEG: Bool
    var gifToMP4: Bool
    var pdfMode: PDFMode
    var audioMode: AudioMode
    var optimizeOffice: Bool
    var archiveContents: ArchiveContents

    var lossy: Bool { imageMode == .smaller }

    static func current() -> OptimizeSettings {
        let d = Prefs.defaults
        let q: VideoQuality = Prefs.value(Prefs.Key.videoQuality, .balanced)
        let codec: VideoCodec = Prefs.value(Prefs.Key.videoCodec, .h264)
        let maxEdgePref = d.integer(forKey: Prefs.Key.videoMaxEdge)
        let crfOverride = d.integer(forKey: Prefs.Key.videoCRFOverride)
        let baseCRF = crfOverride > 0 ? crfOverride : q.crf
        return OptimizeSettings(
            videoQuality: q,
            videoEngine: Prefs.value(Prefs.Key.videoEngine, .auto),
            videoCodec: codec,
            videoMaxEdge: maxEdgePref < 0 ? q.maxLongEdge : maxEdgePref,
            videoFPSCap: Double(d.integer(forKey: Prefs.Key.videoFPSCap)),
            crf: codec == .hevc && crfOverride == 0 ? baseCRF + 5 : baseCRF,
            hdrToSDR: d.bool(forKey: Prefs.Key.hdrToSDR),
            imageMode: Prefs.value(Prefs.Key.imageMode, .lossless),
            lossyQuality: min(95, max(40, d.integer(forKey: Prefs.Key.lossyQuality))),
            imageMaxEdge: d.integer(forKey: Prefs.Key.imageMaxEdge),
            stripMetadata: d.bool(forKey: Prefs.Key.stripMetadata),
            pngMaxEffort: d.bool(forKey: Prefs.Key.pngMaxEffort),
            heicToJPEG: d.bool(forKey: Prefs.Key.heicToJPEG),
            gifToMP4: d.bool(forKey: Prefs.Key.gifToMP4),
            pdfMode: Prefs.value(Prefs.Key.pdfMode, .lossless),
            audioMode: Prefs.value(Prefs.Key.audioMode, .aac),
            optimizeOffice: d.bool(forKey: Prefs.Key.optimizeOffice),
            archiveContents: Prefs.value(Prefs.Key.archiveContents, .lossless)
        )
    }
}

// MARK: - History

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var path: String
    var before: Int64
    var after: Int64
    var date: Date
    var symbol: String
    /// Finds the file again after it’s moved or renamed. Older entries have none.
    var bookmark: Data?

    /// Where the file is now, following moves and renames; nil once it's deleted or in the Trash.
    var currentURL: URL? {
        let fm = FileManager.default
        if let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                  bookmarkDataIsStale: &stale),
               fm.fileExists(atPath: url.path), !Self.inTrash(url) {
                return url
            }
        }
        return fm.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    private static func inTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }
}

enum History {
    static func load() -> [HistoryEntry] {
        guard let data = Prefs.defaults.data(forKey: Prefs.Key.history),
              let list = try? JSONDecoder().decode([HistoryEntry].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [HistoryEntry]) {
        if let data = try? JSONEncoder().encode(Array(list.prefix(30))) {
            Prefs.defaults.set(data, forKey: Prefs.Key.history)
        }
    }
}
