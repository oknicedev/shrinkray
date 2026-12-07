import Foundation
import UniformTypeIdentifiers

enum FileKind: String {
    case video, png, jpeg, gif, svg, heic, bmp, tiff, webp, pdf, audio, office, folder, other

    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "avi", "mkv", "mpg", "mpeg", "webm",
                                               "wmv", "flv", "mts", "m2ts", "3gp", "ogv", "ts", "vob", "dv"]
    /// Containers AVFoundation can't open; these need ffmpeg.
    static let ffmpegOnlyExtensions: Set<String> = ["avi", "mkv", "webm", "wmv", "flv", "ogv", "vob", "ts"]
    static let officeExtensions: Set<String> = ["docx", "xlsx", "pptx", "odt", "ods", "odp", "epub"]

    static func of(_ url: URL) -> FileKind {
        if FileHelper.isDirectory(url) {
            // Packages (.app, .key, .photoslibrary) are folders to the file system; zip them as one.
            return .folder
        }
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "png": return .png
        case "jpg", "jpeg", "jpe", "jfif": return .jpeg
        case "gif": return .gif
        case "svg": return .svg
        case "heic", "heif": return .heic
        case "bmp": return .bmp
        case "tif", "tiff": return .tiff
        case "webp", "avif": return .webp
        case "pdf": return .pdf
        case "wav", "wave", "aif", "aiff", "aifc": return .audio
        default: break
        }
        if officeExtensions.contains(ext) { return .office }
        if videoExtensions.contains(ext) { return .video }
        if let type = UTType(filenameExtension: ext), type.conforms(to: .movie) || type.conforms(to: .video) {
            return .video
        }
        return .other
    }

    /// Whether dropping this on its own does something useful.
    var canOptimize: Bool {
        switch self {
        case .other, .webp, .folder: return false
        default: return true
        }
    }

    var symbol: String {
        switch self {
        case .video: return "film"
        case .png, .jpeg, .heic, .bmp, .tiff, .webp: return "photo"
        case .gif: return "photo.stack"
        case .svg: return "scribble.variable"
        case .pdf: return "doc.richtext"
        case .audio: return "waveform"
        case .office: return "doc.text"
        case .folder: return "folder"
        case .other: return "doc"
        }
    }

    /// Short, plural-friendly noun for the drop card ("3 PNGs").
    var noun: String {
        switch self {
        case .video: return "video"
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .gif: return "GIF"
        case .svg: return "SVG"
        case .heic: return "HEIC"
        case .bmp: return "BMP"
        case .tiff: return "TIFF"
        case .webp: return "image"
        case .pdf: return "PDF"
        case .audio: return "audio file"
        case .office: return "document"
        case .folder: return "folder"
        case .other: return "file"
        }
    }

    /// What will happen to a file of this kind, given the current settings.
    func plan(_ s: OptimizeSettings, ffmpeg: Bool) -> String {
        switch self {
        case .video: return "MP4 · \(s.videoCodec.short) · \(s.videoQuality.title.lowercased())"
        case .png, .jpeg, .gif, .svg, .bmp: return s.lossy ? "smaller, near-lossless" : "lossless"
        case .heic: return s.heicToJPEG ? "→ JPEG" : "lossless"
        case .tiff: return "→ PNG, lossless"
        case .pdf: return s.pdfMode == .lossless ? "lossless" : "smaller images"
        case .audio:
            switch s.audioMode {
            case .aac: return "→ AAC 256k"
            case .alac: return "→ Apple Lossless"
            case .off: return "as is"
            }
        case .office: return "squeeze embedded images"
        case .folder, .webp, .other: return "zip"
        }
    }
}

/// What a drag (or a list of dropped URLs) contains, for the drop card and for routing.
struct DropSummary: Equatable {
    var count = 0
    var folders = 0
    var kinds: [FileKind: Int] = [:]

    init() {}

    init(_ urls: [URL]) {
        count = urls.count
        for url in urls {
            let k = FileKind.of(url)
            if k == .folder { folders += 1 }
            kinds[k, default: 0] += 1
        }
    }

    /// A single folder, or several items, offer zipping.
    var isMulti: Bool { count > 1 || folders > 0 }
    var isRelevant: Bool { isMulti || kinds.keys.contains(where: \.canOptimize) }

    /// "3 PNGs, 1 video" — most common kinds first.
    var description: String {
        if count == 0 { return "Files" }
        let sorted = kinds.sorted { $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value }
        let parts = sorted.prefix(3).map { kind, n -> String in
            let noun = kind.noun
            if n == 1 { return "1 \(noun)" }
            return "\(n) \(noun.hasSuffix("s") ? noun : noun + "s")"
        }
        var text = parts.joined(separator: ", ")
        if sorted.count > 3 { text += " + more" }
        return text
    }

    var symbols: [String] {
        var seen = Set<String>()
        return kinds.sorted { $0.value > $1.value }.map(\.key.symbol).filter { seen.insert($0).inserted }
    }
}
