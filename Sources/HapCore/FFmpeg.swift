import Foundation

/// Everything about running the bundled ffmpeg that the app and the command-line tool share.
public enum FFmpeg {
    public static func arguments(source: URL, destination: URL, format: HapFormat) -> [String] {
        [
            "-hide_banner", "-nostdin", "-nostats",
            "-progress", "pipe:1",
            "-threads", "0",
            "-i", "file:" + source.path,
            // First real video track (not cover art) and first audio track if any;
            // subtitles and data tracks can't go into a HAP .mov.
            "-map", "0:V:0", "-map", "0:a:0?",
            // HAP compresses 4×4 pixel blocks: pad other sizes up with transparent black.
            "-vf", "format=rgba,pad=ceil(iw/4)*4:ceil(ih/4)*4:0:0:color=black@0",
            "-c:v", "hap", "-format", format.rawValue, "-chunks", "12",
            "-c:a", "pcm_s16le", "-ac", "2", "-ar", "48000",
            "-y", "file:" + destination.path,
        ]
    }

    /// Finds ffmpeg: `HAP_CONVERTER_FFMPEG`, the copy next to the running executable
    /// (inside the app bundle, or beside `hapconvert`, symlinks followed), then Homebrew.
    public static func locate(override: String? = nil) -> URL? {
        var candidates: [URL] = []
        if let override = override ?? ProcessInfo.processInfo.environment["HAP_CONVERTER_FFMPEG"] {
            candidates.append(URL(fileURLWithPath: override))
        }
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            candidates.append(exe.deletingLastPathComponent().appendingPathComponent("ffmpeg"))
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/opt/ffmpeg-full/bin/ffmpeg"))
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static func summarizeError(_ log: String) -> String {
        let known = [
            ("matches no streams", "No video track in this file."),
            ("Invalid data found when processing input", "Not a video file ffmpeg can read."),
            ("No such file or directory", "File not found."),
            ("Operation not permitted", "macOS blocked access to this file."),
            ("Permission denied", "No permission to read or write this file."),
            ("No space left on device", "The disk is full."),
        ]
        for (needle, message) in known where log.contains(needle) { return message }
        let lines = log.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.last ?? "ffmpeg stopped with an error."
    }
}
