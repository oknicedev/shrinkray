import Foundation

/// `ShrinkTank --optimize <files…> [--zip] [--each]`
/// Runs the same pipeline as the app, headless, and prints what happened.
/// Uses your current settings; override with `defaults write dev.oknice.shrinkray …`.
enum CLI {
    static func run(_ arguments: [String]) -> Never {
        var zip = false, each = false
        var paths: [String] = []
        for a in arguments {
            switch a {
            case "--zip": zip = true
            case "--each": each = true
            default: paths.append(a)
            }
        }
        let urls = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        guard !urls.isEmpty else { fail("usage: ShrinkTank --optimize <files…> [--zip | --each]") }
        for u in urls where !FileManager.default.fileExists(atPath: u.path) { fail("no such file: \(u.path)") }

        let settings = OptimizeSettings.current()
        let summary = DropSummary(urls)
        let asZip = zip || (!each && (summary.count > 1 || summary.folders > 0))
        let semaphore = DispatchSemaphore(value: 0)
        var failed = false

        Task.detached {
            let units: [[URL]] = asZip ? [urls] : urls.map { [$0] }
            for unit in units {
                let started = Date()
                let token = CancelToken()
                var lastPercent = -1
                let progress: (Double) -> Void = { p in
                    let pct = Int(p * 100)
                    if pct != lastPercent { lastPercent = pct; FileHandle.standardError.write("\r  \(pct)%   ".data(using: .utf8)!) }
                }
                let stage: (String) -> Void = { _ in }
                do {
                    let kind = FileKind.of(unit[0])
                    let r: JobResult
                    if asZip || kind == .folder || (!kind.canOptimize && kind != .webp) {
                        r = try await Pipeline.runArchive(unit, promised: false, settings: settings, token: token,
                                                          progress: progress, stage: stage)
                    } else {
                        r = try await Pipeline.runFile(unit[0], promised: false, settings: settings,
                                                       saveMode: Prefs.saveMode, token: token,
                                                       progress: progress, stage: stage)
                    }
                    FileHandle.standardError.write("\r".data(using: .utf8)!)
                    let secs = String(format: "%.1fs", Date().timeIntervalSince(started))
                    let name = unit.count == 1 ? unit[0].lastPathComponent : "\(unit.count) items"
                    switch r.status {
                    case .optimized:
                        print("✓ \(name) → \(r.output?.lastPathComponent ?? "?")  \(FileHelper.format(r.before)) → \(FileHelper.format(r.after))  (-\(FileHelper.percentSaved(before: r.before, after: r.after))%)  \(r.detail)  \(secs)")
                    case .alreadyOptimal:
                        print("· \(name): \(r.detail)  \(secs)")
                    }
                } catch {
                    FileHandle.standardError.write("\r".data(using: .utf8)!)
                    print("✗ \(unit[0].lastPathComponent): \(error.localizedDescription)")
                    failed = true
                }
            }
            semaphore.signal()
        }
        semaphore.wait()
        exit(failed ? 1 : 0)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write("ShrinkTank: \(message)\n".data(using: .utf8)!)
        exit(2)
    }
}
