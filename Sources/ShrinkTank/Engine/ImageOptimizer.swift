import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageOptim-style optimization: try the best tools, keep whatever is smallest,
/// never keep anything larger than the original.
enum ImageOptimizer {

    // MARK: PNG

    static func png(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        let s = ctx.settings
        var candidates: [URL?] = []
        var source = input

        // 1. Smaller mode: quantize to a palette first (pngquant), then squeeze that.
        if s.lossy || s.imageMaxEdge > 0 {
            if s.imageMaxEdge > 0, let resized = reencode(input, as: .png, maxEdge: s.imageMaxEdge, quality: nil,
                                                          keepMetadata: !s.stripMetadata, ctx: ctx) {
                source = resized
                candidates.append(resized)
            }
            if s.lossy, let pngquant = Optimizer.tool(.pngquant) {
                ctx.stage("Quantizing colors")
                let out = ctx.temp("q.png")
                let low = max(30, s.lossyQuality - 20)
                let r = try await Proc.run(pngquant, ["--quality=\(low)-\(s.lossyQuality)", "--speed", "1",
                                                      "--strip", "--skip-if-larger", "--force", "--output", out.path, source.path],
                                           token: ctx.token)
                // 98/99 = "quality too low" / "skip if larger": not errors, just no candidate.
                if r.ok, FileManager.default.fileExists(atPath: out.path) {
                    source = out
                    candidates.append(out)
                }
            }
        }
        ctx.progress(0.35)

        // 2. Lossless: oxipng (zopfli when asked for max effort).
        if let oxipng = Optimizer.tool(.oxipng) {
            ctx.stage(s.pngMaxEffort ? "Squeezing with Zopfli" : "Squeezing losslessly")
            let out = ctx.temp("o.png")
            var args = ["--quiet", "--alpha", "--out", out.path]
            args += s.pngMaxEffort ? ["-o", "max", "--zopfli"] : ["-o", "4"]
            args += ["--strip", s.stripMetadata ? "safe" : "none"]
            args.append(source.path)
            let r = try await Proc.run(oxipng, args, token: ctx.token)
            if r.ok { candidates.append(out) }
        }
        ctx.progress(1)
        return Optimizer.best(original: input, candidates: candidates,
                              reason: Optimizer.tool(.oxipng) == nil
                                ? "Install PNG tools in Settings → Tools for deeper savings"
                                : "Already perfectly packed")
    }

    // MARK: JPEG

    static func jpeg(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        let s = ctx.settings
        var candidates: [URL?] = []
        var source = input
        var orientation = orientationOf(input)

        if s.lossy || s.imageMaxEdge > 0 {
            ctx.stage(s.lossy ? "Re-encoding" : "Resizing")
            if let out = reencode(input, as: .jpeg, maxEdge: s.imageMaxEdge,
                                  quality: s.lossy ? Double(s.lossyQuality) / 100 : 0.92,
                                  keepMetadata: !s.stripMetadata, ctx: ctx) {
                source = out
                orientation = 1     // the re-encode baked rotation into the pixels
                candidates.append(out)
            }
        }
        ctx.progress(0.3)

        if let jpegtran = Optimizer.tool(.jpegtran) {
            ctx.stage("Optimizing Huffman tables")
            candidates += try await losslessJPEG(source, orientation: orientation, jpegtran: jpegtran, ctx: ctx)
        }
        ctx.progress(1)
        return Optimizer.best(original: input, candidates: candidates,
                              reason: Optimizer.tool(.jpegtran) == nil
                                ? "Install JPEG tools in Settings → Tools to optimize JPEGs"
                                : "Already perfectly packed")
    }

    /// jpegtran, progressive and baseline, keeping whichever is smaller (like ImageOptim).
    /// Stripping EXIF also strips the rotation flag, so a rotated photo is first rotated
    /// losslessly (`-perfect`); if that's impossible, its metadata is kept instead.
    static func losslessJPEG(_ source: URL, orientation: Int, jpegtran: URL, ctx: OptContext) async throws -> [URL] {
        var copy = ctx.settings.stripMetadata ? "icc" : "all"
        var input = source
        if ctx.settings.stripMetadata && orientation != 1 {
            let rotated = ctx.temp("r.jpg")
            let r = try await Proc.run(jpegtran, ["-perfect", "-copy", "icc"] + transform(for: orientation)
                                       + ["-outfile", rotated.path, source.path], token: ctx.token)
            if r.ok { input = rotated } else { copy = "all" }
        }
        var results: [URL] = []
        for progressive in [true, false] {
            let out = ctx.temp(progressive ? "p.jpg" : "b.jpg")
            var args = ["-copy", copy, "-optimize"]
            if progressive { args.append("-progressive") }
            args += ["-outfile", out.path, input.path]
            let r = try await Proc.run(jpegtran, args, token: ctx.token)
            if r.ok { results.append(out) }
        }
        return results
    }

    private static func transform(for orientation: Int) -> [String] {
        switch orientation {
        case 2: return ["-flip", "horizontal"]
        case 3: return ["-rotate", "180"]
        case 4: return ["-flip", "vertical"]
        case 5: return ["-transpose"]
        case 6: return ["-rotate", "90"]
        case 7: return ["-transverse"]
        case 8: return ["-rotate", "270"]
        default: return []
        }
    }

    // MARK: GIF

    static func gif(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        let s = ctx.settings
        if s.gifToMP4, let ffmpeg = Optimizer.tool(.ffmpeg) {
            ctx.stage("Turning GIF into video")
            let out = ctx.temp("g.mp4")
            let r = try await Proc.run(ffmpeg, ["-hide_banner", "-nostdin", "-y", "-i", input.path,
                                                "-movflags", "+faststart", "-pix_fmt", "yuv420p",
                                                "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2",
                                                "-c:v", "libx264", "-crf", "20", "-preset", "slow", out.path],
                                       token: ctx.token)
            if r.ok, FileHelper.size(out) > 0, FileHelper.size(out) < FileHelper.size(input) {
                return .produced(out, ext: "mp4", note: "GIF → MP4")
            }
        }
        guard let gifsicle = Optimizer.tool(.gifsicle) else {
            return .alreadyOptimal("Install GIF tools in Settings → Tools to optimize GIFs")
        }
        ctx.stage("Optimizing frames")
        let out = ctx.temp("o.gif")
        var args = ["-O3", "--no-warnings"]
        if s.stripMetadata { args += ["--no-comments", "--no-names"] }
        if s.lossy { args.append("--lossy=\(max(20, (100 - s.lossyQuality) * 4))") }
        args += ["-o", out.path, input.path]
        let r = try await Proc.run(gifsicle, args, token: ctx.token)
        ctx.progress(1)
        return Optimizer.best(original: input, candidates: [r.ok ? out : nil])
    }

    // MARK: HEIC, BMP, TIFF

    static func heic(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        let s = ctx.settings
        guard s.heicToJPEG || ctx.sharingCopy else {
            return .alreadyOptimal("HEIC is already efficient. Turn on HEIC → JPEG to share with anyone")
        }
        ctx.stage("Converting to JPEG")
        guard let jpg = reencode(input, as: .jpeg, maxEdge: s.imageMaxEdge,
                                 quality: s.lossy ? Double(s.lossyQuality) / 100 : 0.9,
                                 keepMetadata: !s.stripMetadata, ctx: ctx) else {
            throw OptError.failed("Couldn't read this HEIC image")
        }
        var candidates: [URL?] = [jpg]
        if let jpegtran = Optimizer.tool(.jpegtran) {
            candidates += try await losslessJPEG(jpg, orientation: 1, jpegtran: jpegtran, ctx: ctx)
        }
        ctx.progress(1)
        let best = candidates.compactMap { $0 }.min { FileHelper.size($0) < FileHelper.size($1) }!
        return .produced(best, ext: "jpg", note: "HEIC → JPEG")
    }

    /// BMP and plain TIFF become PNG: same pixels, a fraction of the bytes, opens everywhere.
    static func toPNG(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        guard let src = CGImageSourceCreateWithURL(input as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            throw OptError.failed("Couldn't read this image")
        }
        if CGImageSourceGetCount(src) > 1 { return .alreadyOptimal("Multi-page TIFFs are kept as they are") }
        if (props[kCGImagePropertyColorModel] as? String) == (kCGImagePropertyColorModelCMYK as String) {
            return .alreadyOptimal("CMYK print images are kept as they are")
        }
        ctx.stage("Converting to PNG")
        guard let png = reencode(input, as: .png, maxEdge: ctx.settings.imageMaxEdge, quality: nil,
                                 keepMetadata: !ctx.settings.stripMetadata, ctx: ctx) else {
            throw OptError.failed("Couldn't convert this image")
        }
        var candidates: [URL?] = [png]
        if let oxipng = Optimizer.tool(.oxipng) {
            ctx.stage("Squeezing losslessly")
            let out = ctx.temp("o.png")
            let r = try await Proc.run(oxipng, ["--quiet", "--alpha", "-o", "4", "--strip", "safe", "--out", out.path, png.path],
                                       token: ctx.token)
            if r.ok { candidates.append(out) }
        }
        ctx.progress(1)
        return Optimizer.best(original: input, candidates: candidates, ext: "png",
                              note: "\(input.pathExtension.uppercased()) → PNG")
    }

    // MARK: ImageIO helpers

    static func orientationOf(_ url: URL) -> Int {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return 1 }
        return (props[kCGImagePropertyOrientation] as? Int) ?? 1
    }

    /// Decodes and re-encodes with ImageIO, baking in rotation and optionally downscaling.
    static func reencode(_ input: URL, as type: UTType, maxEdge: Int, quality: Double?,
                         keepMetadata: Bool, ctx: OptContext) -> URL? {
        guard let src = CGImageSourceCreateWithURL(input as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let longEdge = max(w, h)
        let target = maxEdge > 0 ? min(maxEdge, longEdge) : longEdge
        guard target > 0 else { return nil }

        let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        let image: CGImage
        if target == longEdge && orientation == 1 {
            // Same size, upright: a plain decode keeps bit depth and every pixel exactly.
            guard let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            image = full
        } else {
            // The thumbnail API is the fast, memory-friendly way to decode + rotate + scale.
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: target,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
            image = thumb
        }

        let ext = type == .png ? "png" : "jpg"
        let out = ctx.temp("e.\(ext)")
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) else { return nil }
        var destProps: [CFString: Any] = [:]
        if keepMetadata {
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyIPTCDictionary,
                        kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary] {
                if let v = props[key] { destProps[key] = v }
            }
        }
        destProps[kCGImagePropertyOrientation] = 1
        if let quality { destProps[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, destProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out
    }
}
