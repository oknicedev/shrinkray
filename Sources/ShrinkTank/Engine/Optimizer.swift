import Foundation

struct OptContext {
    let settings: OptimizeSettings
    let token: CancelToken
    /// Private scratch folder for this job; deleted afterwards.
    let workDir: URL
    let progress: (Double) -> Void
    let stage: (String) -> Void
    /// Files promised by another app (Photos, Mail) are going to someone else: make
    /// HEIC a JPEG so it opens anywhere.
    var sharingCopy = false

    func temp(_ name: String) -> URL {
        workDir.appendingPathComponent("\(UUID().uuidString.prefix(6))-\(name)")
    }
}

enum OptOutcome {
    /// A smaller (or more shareable) file in the work folder, plus the extension it should get.
    case produced(URL, ext: String, note: String?)
    /// Nothing worth saving: the reason is shown to the user.
    case alreadyOptimal(String)
}

enum Optimizer {
    /// Anything that saves less than this is noise; the original is kept.
    static let minimumGain = 0.005

    static func optimize(_ input: URL, kind: FileKind, ctx: OptContext) async throws -> OptOutcome {
        try ctx.token.check()
        switch kind {
        case .video: return try await VideoOptimizer.optimize(input, ctx: ctx)
        case .png: return try await ImageOptimizer.png(input, ctx: ctx)
        case .jpeg: return try await ImageOptimizer.jpeg(input, ctx: ctx)
        case .gif: return try await ImageOptimizer.gif(input, ctx: ctx)
        case .svg: return try await SVGMinifier.optimize(input, ctx: ctx)
        case .heic: return try await ImageOptimizer.heic(input, ctx: ctx)
        case .bmp, .tiff: return try await ImageOptimizer.toPNG(input, ctx: ctx)
        case .pdf: return try await PDFOptimizer.optimize(input, ctx: ctx)
        case .audio: return try await AudioOptimizer.optimize(input, ctx: ctx)
        case .office: return try await OfficeOptimizer.optimize(input, ctx: ctx)
        case .webp: return .alreadyOptimal("Already a modern, efficient format")
        case .folder, .other: return .alreadyOptimal("Nothing to optimize in this kind of file")
        }
    }

    /// Picks the smallest candidate that beats the original by a meaningful margin.
    static func best(original: URL, candidates: [URL?], ext: String? = nil, note: String? = nil,
                     reason: String = "Already as small as it gets") -> OptOutcome {
        let before = FileHelper.size(original)
        let sized = candidates.compactMap { $0 }
            .map { ($0, FileHelper.size($0)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 < $1.1 }
        guard let (url, size) = sized.first,
              Double(size) < Double(before) * (1 - minimumGain) else { return .alreadyOptimal(reason) }
        return .produced(url, ext: ext ?? original.pathExtension, note: note)
    }

    static func tool(_ id: ToolID) -> URL? { ToolLocator.find(id) }
}
