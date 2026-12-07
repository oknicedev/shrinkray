import Foundation

struct JobResult {
    enum Status { case optimized, alreadyOptimal }
    var status: Status
    var output: URL?
    var before: Int64
    var after: Int64
    var detail: String
}

/// Runs one unit of work end to end: scratch folder, optimizer, naming, the move into
/// place, and cleanup. Shared by the app and the command line. Never modifies an
/// original except in "Replace" mode, where it goes to the Trash (recoverable).
enum Pipeline {

    // MARK: Single file

    static func runFile(_ input: URL, promised: Bool, settings: OptimizeSettings, saveMode: SaveMode,
                        token: CancelToken, progress: @escaping (Double) -> Void,
                        stage: @escaping (String) -> Void) async throws -> JobResult {
        let fm = FileManager.default
        let destDir = promised ? Paths.downloads : input.deletingLastPathComponent()
        let work = Paths.scratch(near: destDir)
        defer { try? fm.removeItem(at: work) }

        let before = FileHelper.size(input)
        var ctx = OptContext(settings: settings, token: token, workDir: work, progress: progress, stage: stage)
        ctx.sharingCopy = promised
        let outcome = try await Optimizer.optimize(input, kind: FileKind.of(input), ctx: ctx)
        try token.check()

        switch outcome {
        case .alreadyOptimal(let reason):
            var output: URL?
            if promised {
                // Dragged out of Photos/Mail: still hand over a real file in Downloads.
                let dest = FileHelper.uniqueURL(in: destDir, base: input.deletingPathExtension().lastPathComponent,
                                                ext: input.pathExtension, suffix: "", forceSuffix: false)
                try fm.copyItem(at: input, to: dest)
                output = dest
            }
            return JobResult(status: .alreadyOptimal, output: output, before: before, after: before, detail: reason)

        case .produced(let temp, let ext, let note):
            let base = input.deletingPathExtension().lastPathComponent
            let sameExt = ext.lowercased() == input.pathExtension.lowercased()
            var final: URL

            if saveMode == .replace && !promised {
                // Stage beside the original first, so the original is only trashed once the
                // new file is safely on the same volume.
                let staged = destDir.appendingPathComponent(".shrinktank-\(UUID().uuidString.prefix(8)).\(ext)")
                try fm.moveItem(at: temp, to: staged)
                do {
                    try fm.trashItem(at: input, resultingItemURL: nil)
                    final = sameExt ? input
                        : FileHelper.uniqueURL(in: destDir, base: base, ext: ext, suffix: "optimized", forceSuffix: false)
                } catch {
                    final = FileHelper.uniqueURL(in: destDir, base: base, ext: ext, suffix: "optimized", forceSuffix: sameExt)
                }
                try fm.moveItem(at: staged, to: final)
            } else {
                final = FileHelper.uniqueURL(in: destDir, base: base, ext: ext, suffix: "optimized",
                                             forceSuffix: sameExt && !promised)
                try fm.moveItem(at: temp, to: final)
            }
            FileHelper.copyDates(from: input, to: final)

            let after = FileHelper.size(final)
            var detail: String
            if after < before {
                detail = "\(FileHelper.format(before)) → \(FileHelper.format(after))"
            } else if !sameExt {
                detail = "Converted to .\(ext) · \(FileHelper.format(after))"
            } else {
                detail = FileHelper.format(after)
            }
            if let note, !note.isEmpty { detail += " · \(note)" }
            return JobResult(status: .optimized, output: final, before: before, after: after, detail: detail)
        }
    }

    // MARK: Archive

    static func archiveName(for items: [URL]) -> String {
        if items.count == 1 { return items[0].lastPathComponent }
        let parents = Set(items.map { $0.deletingLastPathComponent().standardizedFileURL })
        let generic: Set<String> = ["Desktop", "Downloads", "Documents", "tmp", "Incoming",
                                    FileManager.default.homeDirectoryForCurrentUser.lastPathComponent]
        if parents.count == 1, let parent = parents.first, !generic.contains(parent.lastPathComponent),
           parent.path != "/" {
            return "\(parent.lastPathComponent) (\(items.count) items)"
        }
        return "Archive (\(items.count) items)"
    }

    static func runArchive(_ items: [URL], promised: Bool, settings: OptimizeSettings, token: CancelToken,
                           progress: @escaping (Double) -> Void,
                           stage: @escaping (String) -> Void) async throws -> JobResult {
        let fm = FileManager.default
        guard let first = items.first else { throw OptError.failed("Nothing to zip") }
        let destDir = promised ? Paths.downloads : first.deletingLastPathComponent()
        let work = Paths.scratch(near: destDir)
        defer { try? fm.removeItem(at: work) }

        let output = FileHelper.uniqueURL(in: destDir, base: archiveName(for: items), ext: "zip",
                                          suffix: "", forceSuffix: false)
        let before = items.reduce(Int64(0)) { $0 + FileHelper.totalSize($1) }
        let ctx = OptContext(settings: settings, token: token, workDir: work, progress: progress, stage: stage)
        let improved = try await Zipper.archive(items: items, output: output, ctx: ctx)
        let after = FileHelper.size(output)

        var parts = ["\(FileHelper.format(before)) → \(FileHelper.format(after))"]
        if improved > 0 { parts.append("\(improved) file\(improved == 1 ? "" : "s") optimized") }
        return JobResult(status: .optimized, output: output, before: before, after: after,
                         detail: parts.joined(separator: " · "))
    }
}
