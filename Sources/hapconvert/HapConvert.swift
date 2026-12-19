import Foundation
import HapCore

let usage = """
Usage: hapconvert [options] <file|folder>...

Converts video to HAP (QuickTime .mov). Folders are searched recursively.
Output is named <name>_HAP.mov, _HAPA.mov, _HAPQ.mov or _HAPQA.mov and never
overwrites an existing file.

Options:
  -q, --quality hap|hapq   Hap (smallest files) or Hap Q (better quality). Default: hap
  -a, --alpha              Keep transparency (Hap Alpha / Hap Q Alpha)
  -o, --output DIR         Save into DIR (created if needed). Default: next to each source
  -j, --jobs N             Files to convert at once. Default: 4
      --ffmpeg PATH        Use this ffmpeg instead of the bundled one
  -h, --help               Show this help
      --version            Show the version

Exit status: 0 if every file converted, 1 if any failed, 2 for a usage error.
"""

struct Options {
    var quality = HapQuality.hap
    var alpha = false
    var output: URL?
    var jobs = 4
    var ffmpeg: String?
    var inputs: [URL] = []
}

enum UsageError: Error { case message(String) }

func parse(_ args: [String]) throws -> Options {
    var o = Options()
    var i = 0
    func value(_ flag: String) throws -> String {
        i += 1
        guard i < args.count else { throw UsageError.message("\(flag) needs a value") }
        return args[i]
    }
    var onlyPaths = false
    while i < args.count {
        let arg = args[i]
        if onlyPaths || !arg.hasPrefix("-") || arg == "-" {
            o.inputs.append(URL(fileURLWithPath: arg))
        } else {
            switch arg {
            case "--": onlyPaths = true
            case "-h", "--help": print(usage); exit(0)
            case "--version": print("hapconvert \(version)"); exit(0)
            case "-a", "--alpha": o.alpha = true
            case "-q", "--quality":
                let v = try value(arg)
                guard let q = ["hap": HapQuality.hap, "hapq": .hapQ, "hap_q": .hapQ][v.lowercased()] else {
                    throw UsageError.message("quality must be hap or hapq, not '\(v)'")
                }
                o.quality = q
            case "-o", "--output":
                o.output = URL(fileURLWithPath: try value(arg), isDirectory: true)
            case "-j", "--jobs":
                let v = try value(arg)
                guard let n = Int(v), n >= 1 else { throw UsageError.message("jobs must be a number, 1 or more") }
                o.jobs = n
            case "--ffmpeg": o.ffmpeg = try value(arg)
            default: throw UsageError.message("unknown option \(arg)")
            }
        }
        i += 1
    }
    guard !o.inputs.isEmpty else { throw UsageError.message("no input files") }
    return o
}

func eprint(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

@MainActor
final class Batch {
    struct Item {
        let source: URL
        var destination: URL?
        var progress: Double?
        var run: FFmpegRun?
    }

    private let ffmpeg: URL
    private let format: HapFormat
    private let folder: URL?
    private let lanes: Int
    private var items: [Item]
    private var next = 0
    private var active: [Int] = []
    private var reserved: Set<String> = []
    private var done = 0
    private(set) var failures = 0
    private var cancelled = false
    private var continuation: CheckedContinuation<Void, Never>?
    private let interactive = isatty(STDERR_FILENO) != 0
    private var lastDraw = Date.distantPast

    init(sources: [URL], ffmpeg: URL, format: HapFormat, folder: URL?, lanes: Int) {
        items = sources.map { Item(source: $0) }
        self.ffmpeg = ffmpeg
        self.format = format
        self.folder = folder
        self.lanes = lanes
    }

    func run() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            pump()
        }
    }

    /// Ctrl-C: stop every ffmpeg; partial outputs are removed as each one exits.
    func cancel() {
        cancelled = true
        for i in active { items[i].run?.cancel() }
    }

    var wasCancelled: Bool { cancelled }

    private func pump() {
        while !cancelled, active.count < lanes, next < items.count { launch(next); next += 1 }
        if active.isEmpty { continuation?.resume(); continuation = nil }
    }

    private func launch(_ i: Int) {
        let source = items[i].source
        let dir = folder ?? source.deletingLastPathComponent()
        let destination = HapOutput.uniqueURL(for: source, format: format, in: dir, reserved: reserved)
        reserved.insert(destination.path)
        items[i].destination = destination
        let run = FFmpegRun(executable: ffmpeg,
                            arguments: FFmpeg.arguments(source: source, destination: destination, format: format))
        run.onProgress = { [weak self] fraction in
            self?.items[i].progress = fraction
            self?.draw()
        }
        run.onExit = { [weak self] status, log in self?.finished(i, status: status, log: log) }
        items[i].run = run
        active.append(i)
        do {
            try run.start()
        } catch {
            active.removeAll { $0 == i }
            fail(i, "Couldn't start ffmpeg: \(error.localizedDescription)")
        }
        draw()
    }

    private func finished(_ i: Int, status: Int32, log: String) {
        active.removeAll { $0 == i }
        let item = items[i]
        if let destination = item.destination {
            reserved.remove(destination.path)
            if status != 0 || cancelled { try? FileManager.default.removeItem(at: destination) }
        }
        if cancelled {
            // Not counted: the user stopped it.
        } else if status == 0, let destination = item.destination {
            done += 1
            line("✓ \(item.source.lastPathComponent) → \(destination.path)")
        } else {
            fail(i, FFmpeg.summarizeError(log))
        }
        pump()
        draw()
    }

    private func fail(_ i: Int, _ message: String) {
        failures += 1
        done += 1
        line("✗ \(items[i].source.lastPathComponent): \(message)")
    }

    /// A permanent line; the live status line is cleared first and redrawn after.
    private func line(_ text: String) {
        if interactive { FileHandle.standardError.write(Data("\r\u{1B}[K".utf8)) }
        eprint(text)
    }

    private func draw(force: Bool = false) {
        guard interactive, !cancelled, !active.isEmpty else { return }
        guard Date().timeIntervalSince(lastDraw) > 0.2 else { return }
        lastDraw = Date()
        let parts = active.map { i -> String in
            let p = items[i].progress.map { String(format: "%3.0f%%", $0 * 100) } ?? "…"
            return "\(items[i].source.lastPathComponent) \(p)"
        }
        var text = "[\(done)/\(items.count)] " + parts.joined(separator: " · ")
        var size = winsize()
        if ioctl(STDERR_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 4, text.count >= Int(size.ws_col) {
            text = String(text.prefix(Int(size.ws_col) - 2)) + "…"
        }
        FileHandle.standardError.write(Data(("\r\u{1B}[K" + text).utf8))
    }

    func clearStatus() {
        if interactive { FileHandle.standardError.write(Data("\r\u{1B}[K".utf8)) }
    }

    var total: Int { items.count }
    var succeeded: Int { done - failures }
}

@main
struct HapConvert {
    @MainActor
    static func main() async {
        let options: Options
        do {
            options = try parse(Array(CommandLine.arguments.dropFirst()))
        } catch UsageError.message(let m) {
            eprint("hapconvert: \(m)\nTry 'hapconvert --help'.")
            exit(2)
        } catch { exit(2) }

        guard let ffmpeg = FFmpeg.locate(override: options.ffmpeg) else {
            eprint("hapconvert: ffmpeg not found. Put it next to hapconvert, or pass --ffmpeg PATH.")
            exit(2)
        }
        for url in options.inputs where !FileManager.default.fileExists(atPath: url.path) {
            eprint("hapconvert: \(url.path): no such file or folder")
            exit(2)
        }
        let sources = VideoFiles.expand(options.inputs)
        guard !sources.isEmpty else {
            eprint("hapconvert: no video files found")
            exit(1)
        }
        if let folder = options.output {
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            catch {
                eprint("hapconvert: can't use output folder: \(error.localizedDescription)")
                exit(2)
            }
        }

        let format = HapFormat(quality: options.quality, alpha: options.alpha)
        let batch = Batch(sources: sources, ffmpeg: ffmpeg, format: format,
                          folder: options.output, lanes: min(options.jobs, sources.count))

        signal(SIGINT, SIG_IGN)
        let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigint.setEventHandler { MainActor.assumeIsolated { batch.cancel() } }
        sigint.resume()

        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Converting videos to HAP")
        await batch.run()
        ProcessInfo.processInfo.endActivity(activity)

        batch.clearStatus()
        if batch.wasCancelled {
            eprint("Stopped. Unfinished files were removed.")
            exit(130)
        }
        eprint("\(format.title): \(batch.succeeded) of \(batch.total) converted"
               + (batch.failures > 0 ? ", \(batch.failures) failed" : ""))
        exit(batch.failures > 0 ? 1 : 0)
    }
}
