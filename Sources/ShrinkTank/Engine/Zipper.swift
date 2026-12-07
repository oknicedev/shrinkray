import Foundation

enum Zipper {
    static let zip = URL(fileURLWithPath: "/usr/bin/zip")

    /// Already-compressed formats are stored, not deflated again: same size, much faster.
    static let storeSuffixes = ".jpg:.jpeg:.png:.gif:.heic:.webp:.avif:.mp4:.mov:.m4v:.mkv:.webm:.mp3:.m4a:.aac:.zip:.gz:.bz2:.xz:.7z:.rar:.dmg:.docx:.xlsx:.pptx:.key:.pages:.numbers"

    /// Packs `items` into `output`. Optionally optimizes files on the way in (on copies:
    /// the originals are never touched). Junk like .DS_Store never makes it in.
    /// Returns how many files inside got smaller.
    static func archive(items: [URL], output: URL, ctx: OptContext) async throws -> Int {
        let fm = FileManager.default
        let staging = ctx.workDir.appendingPathComponent("stage", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let mode = ctx.settings.archiveContents

        // 1. Stage. On APFS copyItem is a clone: instant and takes no space.
        ctx.stage("Gathering files")
        var names: [String] = []
        for item in items {
            try ctx.token.check()
            var name = item.lastPathComponent
            var n = 2
            while names.contains(name) { name = "\(item.deletingPathExtension().lastPathComponent) \(n).\(item.pathExtension)"; n += 1 }
            names.append(name)
            try fm.copyItem(at: item, to: staging.appendingPathComponent(name))
        }

        // 2. Clean out junk and collect what can be optimized.
        let files = cleanAndCollect(staging)

        var improved = 0
        if mode != .off {
            var inner = ctx.settings
            var eligible: Set<FileKind> = [.png, .jpeg, .gif, .svg, .pdf, .office]
            if mode == .lossless {
                inner.imageMode = .lossless
                inner.imageMaxEdge = 0
                inner.pdfMode = .lossless
                inner.gifToMP4 = false
            } else {
                eligible.formUnion([.video, .bmp, .tiff, .audio, .heic])
            }
            let work = files.filter { eligible.contains(FileKind.of($0)) }
            improved = try await optimizeInPlace(work, settings: inner, allowRename: mode == .everything, ctx: ctx)
        }

        // 3. Zip. Paths are relative to the staging folder, so a single dropped folder
        //    unzips as that folder, and loose files unzip as loose files.
        try ctx.token.check()
        ctx.stage("Zipping")
        let base = mode == .off ? 0.0 : 0.6
        let temp = ctx.temp("archive.zip")
        let args = ["-r", "-X", "-y", "-9", "-dc", "-n", storeSuffixes, temp.path] + names
            + ["-x", "*.DS_Store", "-x", "*/__MACOSX/*", "-x", "._*"]
        let r = try await Proc.run(zip, args, cwd: staging, token: ctx.token, onStdoutLine: { line in
            // "  12/  30   adding: …" = done / remaining
            let parts = line.split(separator: "/", maxSplits: 1)
            guard parts.count == 2, let done = Double(parts[0].trimmingCharacters(in: .whitespaces)),
                  let left = Double(parts[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "")
            else { return }
            ctx.progress(base + (1 - base) * done / max(1, done + left))
        })
        guard r.ok else { throw OptError.failed("zip: \(r.lastError)") }
        try fm.moveItem(at: temp, to: output)
        ctx.progress(1)
        return improved
    }

    /// Deletes junk (.DS_Store, AppleDouble files…) and returns the regular files left.
    private static func cleanAndCollect(_ root: URL) -> [URL] {
        let fm = FileManager.default
        var files: [URL] = []
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return [] }
        while let url = e.nextObject() as? URL {
            if FileHelper.isJunk(url.lastPathComponent) {
                if FileHelper.isDirectory(url) { e.skipDescendants() }
                try? fm.removeItem(at: url)
                continue
            }
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if v?.isRegularFile == true && v?.isSymbolicLink != true { files.append(url) }
        }
        return files
    }

    /// Optimizes files inside the staging folder, a few at a time (videos one at a time).
    private static func optimizeInPlace(_ files: [URL], settings: OptimizeSettings, allowRename: Bool,
                                        ctx: OptContext) async throws -> Int {
        guard !files.isEmpty else { return 0 }
        let counter = Counter()
        let videos = files.filter { FileKind.of($0) == .video }
        let others = files.filter { FileKind.of($0) != .video }
        let total = Double(files.count)

        func one(_ url: URL) async throws {
            let kind = FileKind.of(url)
            let sub = OptContext(settings: settings, token: ctx.token, workDir: ctx.workDir,
                                 progress: { _ in }, stage: { _ in })
            let outcome: OptOutcome
            do { outcome = try await Optimizer.optimize(url, kind: kind, ctx: sub) }
            catch OptError.cancelled { throw OptError.cancelled }
            catch { outcome = .alreadyOptimal("") }   // one odd file never sinks the archive
            if case .produced(let temp, let ext, _) = outcome {
                let fm = FileManager.default
                var dest = url
                if ext.lowercased() != url.pathExtension.lowercased() {
                    guard allowRename else { try? fm.removeItem(at: temp); return }
                    dest = FileHelper.uniqueURL(in: url.deletingLastPathComponent(),
                                                base: url.deletingPathExtension().lastPathComponent,
                                                ext: ext, suffix: "optimized", forceSuffix: false)
                }
                try? fm.removeItem(at: url)
                try fm.moveItem(at: temp, to: dest)
                counter.improved()
            }
            let done = counter.finished()
            ctx.stage("Optimizing \(done) of \(Int(total))")
            ctx.progress(0.6 * Double(done) / total)
        }

        ctx.stage("Optimizing 0 of \(Int(total))")
        let width = max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))
        try await withThrowingTaskGroup(of: Void.self) { group in
            var iterator = others.makeIterator()
            for _ in 0..<width { if let f = iterator.next() { group.addTask { try await one(f) } } }
            while try await group.next() != nil {
                if let f = iterator.next() { group.addTask { try await one(f) } }
            }
        }
        for v in videos { try await one(v) }
        return counter.improvedCount
    }

    /// Repacks an unzipped Office/ODF/EPUB document. ODF and EPUB require an uncompressed
    /// `mimetype` entry first; OOXML likes `[Content_Types].xml` first.
    static func repackDocument(_ root: URL, to output: URL, token: CancelToken) async throws {
        let fm = FileManager.default
        var entries = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        entries.removeAll { FileHelper.isJunk($0) }
        if entries.contains("mimetype") {
            let r = try await Proc.run(zip, ["-X", "-0", "-q", output.path, "mimetype"], cwd: root, token: token)
            guard r.ok else { throw OptError.failed("zip: \(r.lastError)") }
            entries.removeAll { $0 == "mimetype" }
        }
        if let i = entries.firstIndex(of: "[Content_Types].xml") { entries.insert(entries.remove(at: i), at: 0) }
        let r = try await Proc.run(zip, ["-r", "-X", "-9", "-q", output.path] + entries, cwd: root, token: token)
        guard r.ok else { throw OptError.failed("zip: \(r.lastError)") }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var done = 0, better = 0
    func finished() -> Int { lock.lock(); defer { lock.unlock() }; done += 1; return done }
    func improved() { lock.lock(); better += 1; lock.unlock() }
    var improvedCount: Int { lock.lock(); defer { lock.unlock() }; return better }
}
