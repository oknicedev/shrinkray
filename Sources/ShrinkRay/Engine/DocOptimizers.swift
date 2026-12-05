import Foundation

// MARK: - PDF

enum PDFOptimizer {
    static func optimize(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        let s = ctx.settings
        var candidates: [URL?] = []
        var source = input
        var note: String?

        // Lossy: Ghostscript re-renders embedded images at a lower resolution.
        if s.pdfMode != .lossless {
            if let gs = Optimizer.tool(.ghostscript) {
                ctx.stage("Downsampling images")
                let out = ctx.temp("g.pdf")
                let preset = s.pdfMode == .screen ? "/screen" : "/ebook"
                let r = try await Proc.run(gs, ["-sDEVICE=pdfwrite", "-dCompatibilityLevel=1.6",
                                                "-dPDFSETTINGS=\(preset)", "-dNOPAUSE", "-dQUIET", "-dBATCH",
                                                "-dDetectDuplicateImages=true", "-dCompressFonts=true",
                                                "-dSubsetFonts=true", "-sOutputFile=\(out.path)", input.path],
                                           token: ctx.token)
                if r.ok, FileHelper.size(out) > 0 { source = out; candidates.append(out); note = "Images downsampled" }
            } else {
                note = "Lossless only (Ghostscript not installed)"
            }
        }
        ctx.progress(0.5)

        // Lossless: rebuild with object streams, recompressed streams, linearized for the web.
        if let qpdf = Optimizer.tool(.qpdf) {
            ctx.stage("Restructuring PDF")
            let out = ctx.temp("q.pdf")
            let r = try await Proc.run(qpdf, ["--object-streams=generate", "--compress-streams=y",
                                              "--recompress-flate", "--compression-level=9",
                                              "--remove-unreferenced-resources=yes", "--linearize",
                                              "--warning-exit-0", source.path, out.path],
                                       token: ctx.token)
            if r.ok { candidates.append(out) }
        }
        ctx.progress(1)
        if Optimizer.tool(.qpdf) == nil && candidates.isEmpty {
            return .alreadyOptimal("Install PDF tools in Settings → Tools to optimize PDFs")
        }
        return Optimizer.best(original: input, candidates: candidates, note: note)
    }
}

// MARK: - Audio

/// Uncompressed WAV/AIFF → AAC (transparent) or Apple Lossless, with Apple's own encoder.
enum AudioOptimizer {
    static func optimize(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        let s = ctx.settings
        guard s.audioMode != .off else { return .alreadyOptimal("Audio conversion is off in Settings") }
        let out = ctx.temp("a.m4a")
        let afconvert = URL(fileURLWithPath: "/usr/bin/afconvert")
        var args = ["-f", "m4af"]
        if s.audioMode == .aac {
            ctx.stage("Encoding AAC")
            // -s 3 = VBR constrained; -q 127 = best encoder quality.
            args += ["-d", "aac", "-b", "256000", "-s", "3", "-q", "127"]
        } else {
            ctx.stage("Encoding Apple Lossless")
            args += ["-d", "alac"]
        }
        args += [input.path, out.path]
        let r = try await Proc.run(afconvert, args, token: ctx.token)
        guard r.ok else { throw OptError.failed("Couldn't convert audio: \(r.lastError)") }
        ctx.progress(1)
        return Optimizer.best(original: input, candidates: [out], ext: "m4a",
                              note: s.audioMode == .aac ? "→ AAC 256k" : "→ Apple Lossless")
    }
}

// MARK: - Office documents & EPUB

/// .docx/.pptx/.xlsx/.odt/.epub are zip files full of pictures. Optimize the pictures,
/// repack at maximum compression. Decks with pasted screenshots often halve.
enum OfficeOptimizer {
    static func optimize(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        guard ctx.settings.optimizeOffice else { return .alreadyOptimal("Document optimization is off in Settings") }
        let fm = FileManager.default
        let root = ctx.workDir.appendingPathComponent("doc-\(UUID().uuidString.prefix(6))")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        ctx.stage("Unpacking")
        let unzip = try await Proc.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", input.path, root.path],
                                       token: ctx.token)
        guard unzip.ok else { throw OptError.failed("This document looks damaged") }

        // Images only: never touch XML, fonts or embedded objects.
        let images = FileHelper.allFiles(in: root).filter { [.png, .jpeg, .gif].contains(FileKind.of($0)) }
        var inner = ctx.settings
        inner.imageMaxEdge = 0          // never resize inside layouts
        inner.gifToMP4 = false
        for (i, image) in images.enumerated() {
            try ctx.token.check()
            ctx.stage("Squeezing image \(i + 1) of \(images.count)")
            let sub = OptContext(settings: inner, token: ctx.token, workDir: ctx.workDir,
                                 progress: { _ in }, stage: { _ in })
            if case .produced(let url, let ext, _) = try await Optimizer.optimize(image, kind: FileKind.of(image), ctx: sub),
               ext.lowercased() == image.pathExtension.lowercased() {
                try? fm.removeItem(at: image)
                try fm.moveItem(at: url, to: image)
            }
            ctx.progress(0.1 + 0.8 * Double(i + 1) / Double(max(1, images.count)))
        }

        ctx.stage("Repacking")
        let out = ctx.temp("d.\(input.pathExtension)")
        try await Zipper.repackDocument(root, to: out, token: ctx.token)
        ctx.progress(1)
        return Optimizer.best(original: input, candidates: [out],
                              note: images.isEmpty ? nil : "\(images.count) embedded image\(images.count == 1 ? "" : "s")")
    }
}

// MARK: - SVG

/// A conservative, built-in SVG cleaner (or svgo, if it's installed). Removes what editors
/// leave behind; never touches path data, so the drawing can't change.
enum SVGMinifier {
    static func optimize(_ input: URL, ctx: OptContext) async throws -> OptOutcome {
        if let svgo = ToolLocator.find("svgo") {
            ctx.stage("Running svgo")
            let out = ctx.temp("s.svg")
            let r = try await Proc.run(svgo, ["--multipass", "-q", "-o", out.path, input.path], token: ctx.token)
            if r.ok { return Optimizer.best(original: input, candidates: [out]) }
        }
        ctx.stage("Cleaning up markup")
        guard let data = try? Data(contentsOf: input), let text = String(data: data, encoding: .utf8) else {
            throw OptError.failed("This SVG isn't valid UTF-8 text")
        }
        let out = ctx.temp("s.svg")
        try minify(text).write(to: out, atomically: true, encoding: .utf8)
        ctx.progress(1)
        return Optimizer.best(original: input, candidates: [out])
    }

    static func minify(_ svg: String) -> String {
        var s = svg
        func sub(_ pattern: String, _ template: String = "", _ options: NSRegularExpression.Options = [.dotMatchesLineSeparators]) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
        }
        sub("<!--(?!\\[).*?-->")                                           // comments (not conditional)
        sub("<\\?xml[^>]*\\?>\\s*")                                         // XML declaration
        sub("<!DOCTYPE[^>\\[]*(\\[[^\\]]*\\])?>\\s*")                       // doctype
        sub("<metadata\\b.*?</metadata>")                                   // editor metadata
        sub("<(sodipodi|inkscape|sketch):[a-zA-Z-]+\\b[^>]*/>")             // editor-only elements
        sub("<(sodipodi|inkscape|sketch):([a-zA-Z-]+)\\b.*?</\\1:\\2>")
        sub("\\s+(sodipodi|inkscape|sketch|serif):[a-zA-Z-]+=\"[^\"]*\"")    // editor-only attributes
        sub("\\s+xmlns:(sodipodi|inkscape|sketch|serif|dc|cc|rdf)=\"[^\"]*\"")
        // Whitespace between tags is only safe to drop when there is no text layout.
        if !s.contains("<text") && !s.contains("<style") && !s.contains(":space=\"preserve\"") {
            sub(">\\s+<", "><")
        }
        sub("[ \\t]+\\n", "\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
