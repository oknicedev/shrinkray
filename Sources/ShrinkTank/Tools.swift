import AppKit
import Foundation

enum ToolID: String, CaseIterable, Identifiable {
    case oxipng, pngquant, jpegtran, gifsicle, qpdf, ffmpeg, ghostscript
    var id: String { rawValue }
}

struct ToolSpec {
    let id: ToolID
    let name: String
    let purpose: String
    let binary: String
    let companions: [String]      // other binaries that ship with it and are needed (ffprobe)
    let brewFormula: String?
    let size: String
    /// Small tools are installed on first launch without asking.
    let automatic: Bool

    static let all: [ToolSpec] = [
        ToolSpec(id: .oxipng, name: "oxipng", purpose: "Lossless PNG compression",
                 binary: "oxipng", companions: [], brewFormula: "oxipng", size: "4 MB", automatic: true),
        ToolSpec(id: .jpegtran, name: "MozJPEG", purpose: "Lossless JPEG optimization",
                 binary: "jpegtran", companions: [], brewFormula: "mozjpeg", size: "2 MB", automatic: true),
        ToolSpec(id: .gifsicle, name: "Gifsicle", purpose: "GIF optimization",
                 binary: "gifsicle", companions: [], brewFormula: "gifsicle", size: "1 MB", automatic: true),
        ToolSpec(id: .pngquant, name: "pngquant", purpose: "Smaller PNGs in “Smaller” mode",
                 binary: "pngquant", companions: [], brewFormula: "pngquant", size: "1 MB", automatic: true),
        ToolSpec(id: .qpdf, name: "qpdf", purpose: "Lossless PDF restructuring",
                 binary: "qpdf", companions: [], brewFormula: "qpdf", size: "8 MB", automatic: true),
        ToolSpec(id: .ffmpeg, name: "ffmpeg", purpose: "Best video compression, plus MKV, WebM, AVI & GIF→MP4",
                 binary: "ffmpeg", companions: ["ffprobe"], brewFormula: nil, size: "≈ 90 MB", automatic: false),
        ToolSpec(id: .ghostscript, name: "Ghostscript", purpose: "Shrinks images inside PDFs (lossy PDF modes)",
                 binary: "gs", companions: [], brewFormula: "ghostscript", size: "≈ 110 MB", automatic: false),
    ]

    static func spec(_ id: ToolID) -> ToolSpec { all.first { $0.id == id }! }
}

/// Finds tools wherever they are: ShrinkTank's own bin folder, Homebrew (both
/// prefixes, including keg-only MozJPEG), MacPorts, or the system.
/// Thread-safe: only touches the file system.
enum ToolLocator {
    static var brew: URL? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func find(_ binary: String) -> URL? {
        var dirs = [Paths.bin.path]
        if binary == "jpegtran" || binary == "cjpeg" {
            // MozJPEG is keg-only in Homebrew; prefer it over libjpeg-turbo's jpegtran.
            dirs += ["/opt/homebrew/opt/mozjpeg/bin", "/usr/local/opt/mozjpeg/bin"]
        }
        dirs += ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin"]
        for dir in dirs {
            let path = "\(dir)/\(binary)"
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    static func find(_ id: ToolID) -> URL? {
        let spec = ToolSpec.spec(id)
        guard let main = find(spec.binary) else { return nil }
        for c in spec.companions where find(c) == nil { return nil }
        return main
    }

    static func has(_ id: ToolID) -> Bool { find(id) != nil }

    /// True if the jpegtran we found is MozJPEG's (better progressive scans).
    static var isMozJPEG: Bool { find("jpegtran")?.path.contains("mozjpeg") == true }
}

enum ToolState: Equatable {
    case missing
    case installing(String, Double?)
    case installed(String)   // path
    case failed(String)

    var isInstalled: Bool { if case .installed = self { return true } else { return false } }
    var isBusy: Bool { if case .installing = self { return true } else { return false } }
}

@MainActor
final class ToolManager: ObservableObject {
    static let shared = ToolManager()

    @Published private(set) var states: [ToolID: ToolState] = [:]
    @Published private(set) var hasBrew = ToolLocator.brew != nil

    private init() { refresh() }

    func refresh() {
        hasBrew = ToolLocator.brew != nil
        for spec in ToolSpec.all where !(states[spec.id]?.isBusy ?? false) {
            states[spec.id] = ToolLocator.find(spec.id).map { .installed($0.path) } ?? .missing
        }
    }

    func state(_ id: ToolID) -> ToolState { states[id] ?? .missing }

    var anyBusy: Bool { states.values.contains(where: \.isBusy) }

    /// Whether we know a way to install it on this Mac.
    func canInstall(_ id: ToolID) -> Bool {
        switch id {
        case .ffmpeg, .oxipng: return true                 // direct downloads
        default: return hasBrew && ToolSpec.spec(id).brewFormula != nil
        }
    }

    /// Tools ShrinkTank put in its own folder can be removed from Settings.
    func isOwned(_ id: ToolID) -> Bool {
        guard case .installed(let path) = state(id) else { return false }
        return path.hasPrefix(Paths.bin.path)
    }

    var missingAutomatic: [ToolID] {
        ToolSpec.all.filter { $0.automatic && !state($0.id).isInstalled }.map(\.id)
    }

    /// First launch: quietly fetch the small tools.
    func installAutomatic() async {
        let wanted = missingAutomatic.filter(canInstall)
        guard !wanted.isEmpty else { return }
        await install(wanted)
    }

    func install(_ ids: [ToolID]) async {
        refresh()
        let todo = ids.filter { !state($0).isInstalled && !state($0).isBusy }
        guard !todo.isEmpty else { return }

        // ffmpeg is always our own static build: one self-contained binary instead of a
        // Homebrew install that drags in ~40 dependencies.
        var direct = todo.filter { $0 == .ffmpeg }
        var viaBrew: [ToolID] = []
        for id in todo where id != .ffmpeg {
            if hasBrew, ToolSpec.spec(id).brewFormula != nil { viaBrew.append(id) }
            else if id == .oxipng { direct.append(id) }
            else { states[id] = .failed("Needs Homebrew") }
        }

        await withTaskGroup(of: Void.self) { group in
            if !viaBrew.isEmpty { group.addTask { await self.brewInstall(viaBrew) } }
            for id in direct { group.addTask { await self.directInstall(id) } }
        }
        refresh()
    }

    func uninstallOwned(_ id: ToolID) {
        let spec = ToolSpec.spec(id)
        for name in [spec.binary] + spec.companions {
            try? FileManager.default.removeItem(at: Paths.bin.appendingPathComponent(name))
        }
        refresh()
    }

    // MARK: Homebrew

    private func brewInstall(_ ids: [ToolID]) async {
        guard let brew = ToolLocator.brew else { return }
        let formulas = ids.compactMap { ToolSpec.spec($0).brewFormula }
        for id in ids { states[id] = .installing("Waiting for Homebrew…", nil) }

        var env = Proc.baseEnvironment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_ANALYTICS"] = "1"
        env["NONINTERACTIVE"] = "1"

        let result = try? await Proc.run(brew, ["install", "--quiet"] + formulas, environment: env,
                                         onStdoutLine: { line in
            // "==> Pouring oxipng--9.1.2.arm64_sequoia.bottle.tar.gz"
            guard line.hasPrefix("==>") else { return }
            let note = line.replacingOccurrences(of: "==> ", with: "")
            Task { @MainActor in
                for id in ids where self.state(id).isBusy {
                    let formula = ToolSpec.spec(id).brewFormula ?? ""
                    if note.lowercased().contains(formula) { self.states[id] = .installing(String(note.prefix(60)), nil) }
                }
            }
        })
        for id in ids {
            if ToolLocator.has(id) {
                states[id] = .installed(ToolLocator.find(id)!.path)
            } else {
                states[id] = .failed(result?.lastError ?? "Homebrew failed")
            }
        }
    }

    // MARK: Direct downloads

    private var arch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "amd64"
        #endif
    }

    private func directInstall(_ id: ToolID) async {
        states[id] = .installing("Starting download…", 0)
        do {
            switch id {
            case .ffmpeg:
                let base = "https://ffmpeg.martin-riedl.de/redirect/latest/macos/\(arch)/release"
                // ffprobe is ~half the size; weight the progress bar accordingly.
                try await fetchZippedBinary(URL(string: "\(base)/ffmpeg.zip")!, binary: "ffmpeg", id: id, range: 0...0.66)
                try await fetchZippedBinary(URL(string: "\(base)/ffprobe.zip")!, binary: "ffprobe", id: id, range: 0.66...1)
            case .oxipng:
                try await fetchOxipng()
            default:
                throw OptError.failed("No direct download")
            }
            states[id] = ToolLocator.find(id).map { .installed($0.path) } ?? .failed("Installed, but it won't run")
        } catch {
            states[id] = .failed(error.localizedDescription)
        }
    }

    private func fetchZippedBinary(_ url: URL, binary: String, id: ToolID, range: ClosedRange<Double>) async throws {
        let label = binary
        let file = try await Downloader.fetch(url) { [weak self] fraction in
            Task { @MainActor in
                let overall = range.lowerBound + (range.upperBound - range.lowerBound) * fraction
                self?.states[id] = .installing("Downloading \(label)… \(Int(overall * 100))%", overall)
            }
        }
        states[id] = .installing("Unpacking \(label)…", range.upperBound)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: file) }
        let r = try await Proc.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", file.path, dir.path])
        guard r.ok else { throw OptError.failed("Couldn't unpack \(label)") }
        try installBinary(named: binary, from: dir)
    }

    private func fetchOxipng() async throws {
        let api = URL(string: "https://api.github.com/repos/oxipng/oxipng/releases/latest")!
        var request = URLRequest(url: api)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ShrinkTank", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let assets = json?["assets"] as? [[String: Any]] ?? []
        let triple = arch == "arm64" ? "aarch64-apple-darwin" : "x86_64-apple-darwin"
        guard let asset = assets.first(where: { ($0["name"] as? String)?.contains(triple) == true && ($0["name"] as? String)?.hasSuffix(".tar.gz") == true }),
              let link = asset["browser_download_url"] as? String, let url = URL(string: link)
        else { throw OptError.failed("No oxipng build for this Mac") }

        let file = try await Downloader.fetch(url) { [weak self] f in
            Task { @MainActor in self?.states[.oxipng] = .installing("Downloading… \(Int(f * 100))%", f) }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: file) }
        let r = try await Proc.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-xzf", file.path, "-C", dir.path])
        guard r.ok else { throw OptError.failed("Couldn't unpack oxipng") }
        try installBinary(named: "oxipng", from: dir)
    }

    /// Finds `name` anywhere under `dir`, moves it into our bin folder and makes sure it runs.
    private func installBinary(named name: String, from dir: URL) throws {
        let fm = FileManager.default
        var found: URL?
        if let e = fm.enumerator(at: dir, includingPropertiesForKeys: nil) {
            for case let url as URL in e where url.lastPathComponent == name && !FileHelper.isDirectory(url) {
                found = url; break
            }
        }
        guard let source = found else { throw OptError.failed("\(name) wasn't in the download") }
        let dest = Paths.bin.appendingPathComponent(name)
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: source, to: dest)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        removexattr(dest.path, "com.apple.quarantine", 0)
    }
}

/// URLSession download with a progress callback.
final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, Error>?
    private let onProgress: (Double) -> Void

    private init(onProgress: @escaping (Double) -> Void) { self.onProgress = onProgress }

    static func fetch(_ url: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        let d = Downloader(onProgress: progress)
        let session = URLSession(configuration: .default, delegate: d, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { c in
            d.continuation = c
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            continuation?.resume(throwing: OptError.failed("Download failed (HTTP \(http.statusCode))"))
            continuation = nil
            return
        }
        // The file at `location` is deleted when this returns.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("sr-dl-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            continuation?.resume(returning: keep)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}
