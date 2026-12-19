import AppKit
import Foundation
import HapCore

struct Job: Identifiable {
    enum State { case queued, converting, done, failed, stopped }

    let id = UUID()
    let source: URL
    var state: State = .queued
    var progress: Double?
    var format: HapFormat?
    var output: URL?
    var error: String?
    var log = ""

    var name: String { source.lastPathComponent }
}

@MainActor
final class Converter: ObservableObject {
    static let shared = Converter()

    @Published private(set) var jobs: [Job] = []
    @Published private(set) var isRunning = false
    @Published var quality: HapQuality {
        didSet { defaults.set(quality.rawValue, forKey: Keys.quality) }
    }
    @Published var alpha: Bool {
        didSet { defaults.set(alpha, forKey: Keys.alpha) }
    }
    var format: HapFormat { HapFormat(quality: quality, alpha: alpha) }
    @Published var lanes: Int {
        didSet { defaults.set(lanes, forKey: Keys.lanes); pump() }
    }
    @Published var outputFolder: URL {
        didSet { defaults.set(outputFolder.path, forKey: Keys.output) }
    }
    let ffmpegURL: URL?

    /// Up to one job per CPU core (12 on an M2 Max), never fewer than 4.
    static let laneRange = 1...max(4, ProcessInfo.processInfo.activeProcessorCount)

    private let defaults = UserDefaults.standard
    private var runs: [UUID: FFmpegRun] = [:]
    private var reservedOutputs: Set<String> = []
    private var activity: NSObjectProtocol?

    private enum Keys {
        static let quality = "quality", alpha = "alpha", lanes = "lanes", output = "outputFolder"
    }

    private init() {
        quality = HapQuality(rawValue: defaults.string(forKey: Keys.quality) ?? "") ?? .hap
        alpha = defaults.bool(forKey: Keys.alpha)
        let savedLanes = defaults.integer(forKey: Keys.lanes)
        lanes = Self.laneRange.contains(savedLanes) ? savedLanes : 4
        if let path = defaults.string(forKey: Keys.output) {
            outputFolder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            outputFolder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("HAP Converter", isDirectory: true)
        }
        ffmpegURL = FFmpeg.locate()
    }

    // MARK: - Status

    func count(_ state: Job.State) -> Int { jobs.lazy.filter { $0.state == state }.count }

    var canStart: Bool {
        !isRunning && ffmpegURL != nil && jobs.contains { $0.state == .queued || $0.state == .stopped }
    }

    var statusText: String {
        guard !jobs.isEmpty else { return "" }
        var parts = ["\(count(.done)) of \(jobs.count) done"]
        let failed = count(.failed)
        if failed > 0 { parts.append("\(failed) failed") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Adding and removing files

    /// Scans folders off the main thread (they can be huge or on a network volume).
    func add(_ urls: [URL]) {
        Task.detached(priority: .userInitiated) {
            let found = VideoFiles.expand(urls)
            await MainActor.run { Converter.shared.append(found) }
        }
    }

    private func append(_ urls: [URL]) {
        var known = Set(jobs.filter { $0.state == .queued || $0.state == .converting }
            .map { $0.source.standardizedFileURL.path })
        for url in urls where known.insert(url.standardizedFileURL.path).inserted {
            jobs.append(Job(source: url))
        }
        pump()
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Videos"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func remove(_ ids: Set<UUID>) {
        for id in ids { cancelRun(id) }
        jobs.removeAll { ids.contains($0.id) }
        updateDockBadge()
    }

    func clearFinished() {
        jobs.removeAll { $0.state == .done }
    }

    func retry(_ ids: Set<UUID>) {
        for i in jobs.indices where ids.contains(jobs[i].id)
            && (jobs[i].state == .failed || jobs[i].state == .stopped) {
            reset(&jobs[i])
        }
        pump()
    }

    // MARK: - Output folder

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Output Folder"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = outputFolder
        if panel.runModal() == .OK, let url = panel.url { outputFolder = url }
    }

    func revealOutputFolder() {
        try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(outputFolder)
    }

    func reveal(_ urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.isEmpty { NSSound.beep() } else { NSWorkspace.shared.activateFileViewerSelecting(existing) }
    }

    // MARK: - Running

    func start() {
        guard canStart else { return }
        do {
            try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Can't use the output folder"
            alert.runModal()
            return
        }
        for i in jobs.indices where jobs[i].state == .stopped { reset(&jobs[i]) }
        isRunning = true
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Converting videos to HAP"
        )
        pump()
    }

    func stop() {
        guard isRunning else { return }
        for id in Array(runs.keys) { cancelRun(id) }
        finish(notify: false)
    }

    /// Starts queued files until `lanes` are busy; finishes when nothing is left.
    private func pump() {
        guard isRunning, let ffmpeg = ffmpegURL else { return }
        while runs.count < lanes, let i = jobs.firstIndex(where: { $0.state == .queued }) {
            launch(at: i, ffmpeg: ffmpeg)
        }
        updateDockBadge()
        if runs.isEmpty { finish(notify: true) }
    }

    private func launch(at i: Int, ffmpeg: URL) {
        let id = jobs[i].id
        let format = self.format
        let destination = uniqueOutputURL(for: jobs[i].source, format: format)
        reservedOutputs.insert(destination.path)
        jobs[i].state = .converting
        jobs[i].progress = 0
        jobs[i].format = format
        jobs[i].output = destination
        jobs[i].error = nil

        let run = FFmpegRun(
            executable: ffmpeg,
            arguments: FFmpeg.arguments(source: jobs[i].source, destination: destination, format: format)
        )
        let token = ObjectIdentifier(run)
        run.onProgress = { [weak self] fraction in
            self?.setProgress(id, fraction)
        }
        run.onExit = { [weak self] status, log in
            self?.finished(id, run: token, destination: destination, status: status, log: log)
        }
        runs[id] = run
        do {
            try run.start()
        } catch {
            runs[id] = nil
            reservedOutputs.remove(destination.path)
            jobs[i].state = .failed
            jobs[i].error = "Couldn't start ffmpeg: \(error.localizedDescription)"
        }
    }

    /// Only publishes when the whole percent changes: ffmpeg reports twice a second
    /// per file, and every publish redraws the table.
    private func setProgress(_ id: UUID, _ fraction: Double?) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state == .converting else { return }
        if let old = jobs[i].progress, let new = fraction, Int(old * 100) == Int(new * 100) { return }
        if jobs[i].progress == nil, fraction == nil { return }
        jobs[i].progress = fraction
    }

    private func finished(_ id: UUID, run: ObjectIdentifier, destination: URL, status: Int32, log: String) {
        reservedOutputs.remove(destination.path)
        guard runs[id].map(ObjectIdentifier.init) == run else {
            // A stopped run that was still exiting when the file was started again.
            try? FileManager.default.removeItem(at: destination)
            pump()
            return
        }
        runs[id] = nil
        guard let i = jobs.firstIndex(where: { $0.id == id }) else {
            // Removed from the list while converting.
            try? FileManager.default.removeItem(at: destination)
            pump()
            return
        }
        jobs[i].log = log
        if jobs[i].state == .stopped {
            try? FileManager.default.removeItem(at: destination)
        } else if status == 0 {
            jobs[i].state = .done
            jobs[i].progress = 1
        } else {
            jobs[i].state = .failed
            jobs[i].error = FFmpeg.summarizeError(log)
            try? FileManager.default.removeItem(at: destination)
        }
        pump()
        updateDockBadge()
    }

    private func cancelRun(_ id: UUID) {
        guard let run = runs[id] else { return }
        update(id) { $0.state = .stopped; $0.progress = nil }
        run.cancel()
    }

    private func finish(notify: Bool) {
        guard isRunning else { return }
        isRunning = false
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        updateDockBadge()
        if notify, !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    private func update(_ id: UUID, _ change: (inout Job) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { change(&jobs[i]) }
    }

    private func reset(_ job: inout Job) {
        job.state = .queued
        job.progress = nil
        job.error = nil
        job.output = nil
    }

    private func updateDockBadge() {
        let left = count(.queued) + count(.converting)
        NSApp.dockTile.badgeLabel = isRunning && left > 0 ? "\(left)" : nil
    }

    // MARK: - ffmpeg

    // MARK: - Files

    private func uniqueOutputURL(for source: URL, format: HapFormat) -> URL {
        HapOutput.uniqueURL(for: source, format: format, in: outputFolder, reserved: reservedOutputs)
    }
}
