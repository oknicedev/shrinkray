import AppKit
import Foundation

enum Paths {
    static let appSupport: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("ShrinkTank", isDirectory: true)
        // Before the rename the app was called ShrinkRay: bring its downloaded tools along.
        let legacy = base.appendingPathComponent("ShrinkRay", isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path), fm.fileExists(atPath: legacy.path) {
            try? fm.moveItem(at: legacy, to: url)
        }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Tools ShrinkTank downloads itself (ffmpeg, oxipng without Homebrew) live here.
    static let bin: URL = {
        let url = appSupport.appendingPathComponent("bin", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static var downloads: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    }

    /// A scratch directory on the same volume as `near`, so the final move is a rename,
    /// not a multi-gigabyte copy. Falls back to the system temp directory.
    static func scratch(near: URL) -> URL {
        let fm = FileManager.default
        if let url = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: near, create: true) {
            return url
        }
        let url = fm.temporaryDirectory.appendingPathComponent("ShrinkTank-\(UUID().uuidString)")
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum FileHelper {
    static func size(_ url: URL) -> Int64 {
        // Read straight from disk: URL.resourceValues caches per URL, so a file replaced
        // in place would report its old size.
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    static func allFiles(in root: URL) -> [URL] {
        var out: [URL] = []
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        while let url = e.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { out.append(url) }
        }
        return out
    }

    /// Total bytes of a file, or of everything inside a folder.
    static func totalSize(_ url: URL) -> Int64 {
        guard isDirectory(url) else { return size(url) }
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) {
            for case let file as URL in e {
                let v = try? file.resourceValues(forKeys: Set(keys))
                if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
            }
        }
        return total
    }

    static func format(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = bytes < 1000 ? [.useBytes] : [.useKB, .useMB, .useGB, .useTB]
        return f.string(fromByteCount: max(0, bytes))
    }

    /// `dir/base.ext`, or if that exists (or `forceSuffix`), `dir/base (suffix).ext`,
    /// `dir/base (suffix 2).ext`, ...
    static func uniqueURL(in dir: URL, base: String, ext: String, suffix: String, forceSuffix: Bool) -> URL {
        let fm = FileManager.default
        func make(_ name: String) -> URL {
            ext.isEmpty ? dir.appendingPathComponent(name) : dir.appendingPathComponent(name).appendingPathExtension(ext)
        }
        if !forceSuffix {
            let plain = make(base)
            if !fm.fileExists(atPath: plain.path) { return plain }
        }
        var i = 1
        while true {
            let name: String
            if suffix.isEmpty { name = "\(base) \(i + 1)" }       // "Archive 2.zip", like Finder
            else { name = i == 1 ? "\(base) (\(suffix))" : "\(base) (\(suffix) \(i))" }
            let candidate = make(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            i += 1
        }
    }

    /// Keeps the new file sorted next to the original in Finder.
    static func copyDates(from source: URL, to destination: URL) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: source.path),
              let created = attrs[.creationDate] as? Date else { return }
        try? FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: destination.path)
    }

    /// Junk that never belongs in an archive you send to someone.
    static func isJunk(_ name: String) -> Bool {
        if name.hasPrefix("._") { return true }
        return [".DS_Store", "Thumbs.db", "desktop.ini", ".Spotlight-V100", ".Trashes",
                ".fseventsd", "__MACOSX", ".TemporaryItems", "Icon\r", ".localized"].contains(name)
    }

    static func percentSaved(before: Int64, after: Int64) -> Int {
        guard before > 0 else { return 0 }
        return Int(((1 - Double(after) / Double(before)) * 100).rounded())
    }
}

/// Opt-in tracing to ~/Library/Logs/ShrinkTank.log:
///   defaults write dev.oknice.shrinkray debugLog -bool true
enum Log {
    private static let enabled = UserDefaults.standard.bool(forKey: "debugLog")
    private static let queue = DispatchQueue(label: "dev.oknice.shrinkray.log")
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/ShrinkTank.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func write(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        let line = "\(formatter.string(from: Date())) \(message())\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }
}

// MARK: - Processes

/// Cancels a job: flips a flag the optimizers check and terminates any child process.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var processes: [ObjectIdentifier: Process] = [:]

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let running = Array(processes.values)
        lock.unlock()
        for p in running where p.isRunning { p.terminate() }
    }

    /// Returns false if the token was already cancelled (the process should not start).
    fileprivate func track(_ p: Process) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { return false }
        processes[ObjectIdentifier(p)] = p
        return true
    }

    fileprivate func untrack(_ p: Process) {
        lock.lock(); processes[ObjectIdentifier(p)] = nil; lock.unlock()
    }

    func check() throws {
        if isCancelled { throw OptError.cancelled }
    }
}

struct ProcResult {
    var status: Int32
    var stdout: String
    var stderr: String
    var ok: Bool { status == 0 }

    /// The most useful line of stderr for an error message.
    var lastError: String {
        let lines = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.last(where: { !$0.isEmpty }) ?? "exit code \(status)"
    }
}

enum Proc {
    static let searchPATH = "\(Paths.bin.path):/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/opt/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    static var baseEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPATH
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        return env
    }

    /// Runs a child process. Lines of stdout/stderr can be observed as they arrive
    /// (for progress), and the full output is returned. Throws `OptError.cancelled`
    /// if the token was cancelled before or during the run.
    static func run(_ executable: URL, _ arguments: [String],
                    cwd: URL? = nil,
                    environment: [String: String]? = nil,
                    token: CancelToken? = nil,
                    onStdoutLine: ((String) -> Void)? = nil,
                    onStderrLine: ((String) -> Void)? = nil) async throws -> ProcResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment ?? baseEnvironment
        if let cwd { process.currentDirectoryURL = cwd }
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        if let token, !token.track(process) { throw OptError.cancelled }
        defer { token?.untrack(process) }

        Log.write("run \(executable.lastPathComponent) \(arguments.joined(separator: " "))")

        let collector = OutputCollector(onStdoutLine: onStdoutLine, onStderrLine: onStderrLine)
        let group = DispatchGroup()
        group.enter(); group.enter(); group.enter()

        outPipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; group.leave() } else { collector.add(data, isError: false) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; group.leave() } else { collector.add(data, isError: true) }
        }
        process.terminationHandler = { _ in group.leave() }

        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            throw OptError.failed("Couldn't start \(executable.lastPathComponent): \(error.localizedDescription)")
        }

        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            group.notify(queue: .global()) { c.resume() }
        }
        if token?.isCancelled == true { throw OptError.cancelled }
        let (out, err) = collector.finish()
        return ProcResult(status: process.terminationStatus, stdout: out, stderr: err)
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data(), err = Data()
    private var outLine = Data(), errLine = Data()
    private let onStdoutLine: ((String) -> Void)?
    private let onStderrLine: ((String) -> Void)?
    private static let maxKeep = 4 << 20

    init(onStdoutLine: ((String) -> Void)?, onStderrLine: ((String) -> Void)?) {
        self.onStdoutLine = onStdoutLine
        self.onStderrLine = onStderrLine
    }

    func add(_ data: Data, isError: Bool) {
        lock.lock()
        var lines: [String] = []
        if isError {
            if err.count < Self.maxKeep { err.append(data) } else { err = err.suffix(Self.maxKeep / 2) + data }
            if onStderrLine != nil { lines = split(&errLine, data) }
        } else {
            if out.count < Self.maxKeep { out.append(data) }
            if onStdoutLine != nil { lines = split(&outLine, data) }
        }
        lock.unlock()
        let handler = isError ? onStderrLine : onStdoutLine
        lines.forEach { handler?($0) }
    }

    /// Splits on \n and \r (ffmpeg and zip overwrite lines with \r).
    private func split(_ buffer: inout Data, _ data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        while let i = buffer.firstIndex(where: { $0 == 10 || $0 == 13 }) {
            let line = buffer[buffer.startIndex..<i]
            buffer.removeSubrange(buffer.startIndex...i)
            if !line.isEmpty { lines.append(String(decoding: line, as: UTF8.self)) }
        }
        return lines
    }

    func finish() -> (String, String) {
        lock.lock(); defer { lock.unlock() }
        return (String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }
}

enum OptError: LocalizedError {
    case cancelled
    case needsTool(ToolID, String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: return "Cancelled"
        case .needsTool(_, let why): return why
        case .failed(let m): return m
        }
    }
}
