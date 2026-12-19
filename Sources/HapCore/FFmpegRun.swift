import Foundation

/// One ffmpeg process. Reports progress (0…1, or nil when the length is
/// unknown) and, once the process and both pipes are finished, its exit
/// status and the tail of its log. Callbacks arrive on the main actor.
public final class FFmpegRun {
    public var onProgress: (@MainActor (Double?) -> Void)?
    public var onExit: (@MainActor (_ status: Int32, _ log: String) -> Void)?

    private let process = Process()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let lock = NSLock()
    private var stdoutBuffer = Data()
    private var stderrBuffer = Data()
    private var log = Data()
    private var duration: Double?
    private var status: Int32 = -1
    private var pending = 3 // stdout EOF, stderr EOF, process exit

    private static let maxLog = 64 * 1024

    public init(executable: URL, arguments: [String]) {
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
    }

    public func start() throws {
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.received(handle.availableData, from: handle, isStdout: true)
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.received(handle.availableData, from: handle, isStdout: false)
        }
        process.terminationHandler = { [weak self] process in
            guard let self else { return }
            self.lock.lock(); self.status = process.terminationStatus; self.lock.unlock()
            self.partFinished()
        }
        try process.run()
    }

    /// Asks ffmpeg to stop (SIGTERM); `onExit` still fires afterwards.
    public func cancel() {
        if process.isRunning { process.terminate() }
    }

    // MARK: - Pipe handling (background threads)

    private func received(_ data: Data, from handle: FileHandle, isStdout: Bool) {
        if data.isEmpty {
            handle.readabilityHandler = nil
            partFinished()
            return
        }
        lock.lock()
        let lines: [String]
        if isStdout {
            stdoutBuffer.append(data)
            lines = Self.takeLines(from: &stdoutBuffer)
        } else {
            log.append(data)
            if log.count > Self.maxLog { log.removeFirst(log.count - Self.maxLog) }
            stderrBuffer.append(data)
            lines = Self.takeLines(from: &stderrBuffer)
        }
        lock.unlock()
        if isStdout { handleProgress(lines) } else { handleLog(lines) }
    }

    /// `-progress pipe:1` writes key=value lines; out_time_us is the position.
    private func handleProgress(_ lines: [String]) {
        for line in lines where line.hasPrefix("out_time_us=") {
            guard let micros = Double(line.dropFirst("out_time_us=".count)), micros >= 0 else { continue }
            lock.lock(); let total = duration; lock.unlock()
            let fraction = total.map { min(1, micros / 1_000_000 / $0) }
            deliver { $0.onProgress?(fraction) }
        }
    }

    /// The input's length comes from ffmpeg's "Duration: 00:01:23.45," line.
    private func handleLog(_ lines: [String]) {
        for line in lines {
            guard let range = line.range(of: "Duration: ") else { continue }
            let value = line[range.upperBound...].prefix { $0 != "," }
            let parts = value.split(separator: ":").compactMap { Double($0) }
            guard parts.count == 3 else { continue }
            let seconds = parts[0] * 3600 + parts[1] * 60 + parts[2]
            lock.lock()
            if duration == nil, seconds > 0 { duration = seconds }
            lock.unlock()
        }
    }

    private func partFinished() {
        lock.lock()
        pending -= 1
        let done = pending == 0
        let status = self.status
        let text = String(decoding: log, as: UTF8.self)
        lock.unlock()
        if done { deliver { $0.onExit?(status, text) } }
    }

    private func deliver(_ body: @escaping @MainActor (FFmpegRun) -> Void) {
        Task { @MainActor in body(self) }
    }

    private static func takeLines(from buffer: inout Data) -> [String] {
        var lines: [String] = []
        while let i = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let line = buffer[buffer.startIndex..<i]
            if !line.isEmpty { lines.append(String(decoding: line, as: UTF8.self)) }
            buffer.removeSubrange(buffer.startIndex...i)
        }
        return lines
    }
}
