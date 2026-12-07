import AppKit
import Foundation

@MainActor
final class Job: ObservableObject, Identifiable {
    enum Work {
        case file(URL)
        case archive([URL])
    }

    enum Phase: Equatable { case queued, running, optimized, alreadyOptimal, failed, cancelled }

    let id = UUID()
    let work: Work
    let promised: Bool
    let title: String
    let symbol: String
    let isVideo: Bool
    let token = CancelToken()

    @Published var phase: Phase = .queued
    @Published var progress: Double = 0
    @Published var stage = "Queued"
    @Published var detail = ""
    @Published var before: Int64 = 0
    @Published var after: Int64 = 0
    @Published var output: URL?
    @Published var neededTool: ToolID?

    init(work: Work, promised: Bool) {
        self.work = work
        self.promised = promised
        switch work {
        case .file(let url):
            let kind = FileKind.of(url)
            title = url.lastPathComponent
            symbol = kind.symbol
            isVideo = kind == .video
        case .archive(let urls):
            title = Pipeline.archiveName(for: urls) + ".zip"
            symbol = "archivebox"
            isVideo = false
        }
    }

    var isFinished: Bool { ![.queued, .running].contains(phase) }
    var saved: Int64 { max(0, before - after) }
    var percent: Int { FileHelper.percentSaved(before: before, after: after) }
    var isArchive: Bool { if case .archive = work { return true } else { return false } }
}

/// The queue. Up to three jobs at a time, but only one video: a video encode already
/// uses every core, and two would just both be slow.
@MainActor
final class JobCenter: ObservableObject {
    static let shared = JobCenter()

    @Published private(set) var jobs: [Job] = []
    @Published private(set) var history: [HistoryEntry] = History.load()
    /// Bumped when a batch finishes, so the HUD can celebrate.
    @Published private(set) var batchCompletions = 0

    private let maxConcurrent = 3

    var running: [Job] { jobs.filter { $0.phase == .running } }
    var isBusy: Bool { jobs.contains { !$0.isFinished } }
    var batchSaved: Int64 { jobs.reduce(0) { $0 + $1.saved } }
    var batchBefore: Int64 { jobs.filter { $0.phase == .optimized }.reduce(0) { $0 + $1.before } }

    // MARK: Submitting

    /// Routes a drop. Several items (or any folder) become one zip unless `mode` says
    /// otherwise; a lone file that can't be optimized is zipped too (text, CSV and logs
    /// compress beautifully).
    func submit(_ urls: [URL], mode: MultiDrop? = nil, promised: Bool = false) {
        let urls = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        let summary = DropSummary(urls)
        let mode = mode ?? .zip   // the drop card lets people pick; elsewhere several files make a zip
        Log.write("submit \(urls.count) item(s), mode \(mode.rawValue)")

        if (summary.count > 1 || summary.folders > 0) && mode == .zip {
            enqueue(Job(work: .archive(urls), promised: promised))
        } else {
            for url in urls {
                let kind = FileKind.of(url)
                if kind == .folder || !kind.canOptimize && kind != .webp {
                    enqueue(Job(work: .archive([url]), promised: promised))
                } else {
                    enqueue(Job(work: .file(url), promised: promised))
                }
            }
        }
        pump()
    }

    private func enqueue(_ job: Job) {
        // Start a fresh batch if the last one is over.
        if !isBusy && !jobs.isEmpty { jobs.removeAll() }
        jobs.append(job)
    }

    func cancel(_ job: Job) {
        job.token.cancel()
        if job.phase == .queued { job.phase = .cancelled; job.stage = "Cancelled"; checkBatchDone() }
    }

    func cancelAll() { jobs.filter { !$0.isFinished }.forEach(cancel) }

    func clear() {
        guard !isBusy else { return }
        jobs.removeAll()
    }

    // MARK: Running

    private func pump() {
        while running.count < maxConcurrent,
              let next = jobs.first(where: { $0.phase == .queued && !($0.isVideo && running.contains(where: \.isVideo)) }) {
            start(next)
        }
    }

    private func start(_ job: Job) {
        job.phase = .running
        job.stage = "Starting"
        let settings = OptimizeSettings.current()
        let saveMode = Prefs.saveMode
        let token = job.token
        let work = job.work
        let promised = job.promised
        let throttle = Throttle()

        let progress: (Double) -> Void = { [weak job] p in
            guard throttle.allow(p >= 1) else { return }
            Task { @MainActor in if let job, job.phase == .running { job.progress = p } }
        }
        let stage: (String) -> Void = { [weak job] s in
            Task { @MainActor in if let job, job.phase == .running { job.stage = s } }
        }

        Task.detached(priority: .userInitiated) {
            let result: Result<JobResult, Error>
            do {
                switch work {
                case .file(let url):
                    result = .success(try await Pipeline.runFile(url, promised: promised, settings: settings,
                                                                 saveMode: saveMode, token: token,
                                                                 progress: progress, stage: stage))
                case .archive(let urls):
                    result = .success(try await Pipeline.runArchive(urls, promised: promised, settings: settings,
                                                                    token: token, progress: progress, stage: stage))
                }
            } catch {
                result = .failure(error)
            }
            await MainActor.run { self.finish(job, result) }
        }
    }

    private func finish(_ job: Job, _ result: Result<JobResult, Error>) {
        switch result {
        case .success(let r):
            job.before = r.before
            job.after = r.after
            job.output = r.output
            job.detail = r.detail
            job.progress = 1
            job.phase = r.status == .optimized ? .optimized : .alreadyOptimal
            if r.status == .optimized, let out = r.output {
                Prefs.addStats(saved: max(0, r.before - r.after), files: 1)
                record(job, output: out)
                if job.isArchive || job.promised || Prefs.revealSingle {
                    NSWorkspace.shared.activateFileViewerSelecting([out])
                }
            } else if job.promised, let out = r.output {
                NSWorkspace.shared.activateFileViewerSelecting([out])
            }
        case .failure(OptError.cancelled):
            job.phase = .cancelled
            job.detail = "Cancelled"
        case .failure(let error):
            job.phase = .failed
            job.detail = error.localizedDescription
            if case OptError.needsTool(let tool, _) = error { job.neededTool = tool }
            Log.write("failed \(job.title): \(error.localizedDescription)")
        }
        job.stage = ""
        checkBatchDone()
        pump()
    }

    private func checkBatchDone() {
        guard !isBusy, !jobs.isEmpty else { return }
        batchCompletions += 1
        if Prefs.playSound {
            let anyWin = jobs.contains { $0.phase == .optimized }
            NSSound(named: anyWin ? "Glass" : "Tink")?.play()
        }
    }

    private func record(_ job: Job, output: URL) {
        let entry = HistoryEntry(name: output.lastPathComponent, path: output.path, before: job.before,
                                 after: job.after, date: Date(), symbol: job.symbol,
                                 bookmark: try? output.bookmarkData())
        history.insert(entry, at: 0)
        if history.count > 30 { history.removeLast(history.count - 30) }
        History.save(history)
    }

    func clearHistory() {
        history.removeAll()
        History.save(history)
    }
}

/// At most ~20 UI updates a second from a chatty progress source.
private final class Throttle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    func allow(_ force: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        guard force || now.timeIntervalSince(last) > 0.05 else { return false }
        last = now
        return true
    }
}
