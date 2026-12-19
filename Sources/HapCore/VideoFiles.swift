import Foundation
import UniformTypeIdentifiers

public enum VideoFiles {
    static let extensions: Set<String> = [
        "mov", "mp4", "m4v", "mkv", "webm", "avi", "mxf", "mpg", "mpeg", "m2v", "ts", "mts",
        "m2ts", "wmv", "flv", "ogv", "3gp", "dv", "gif", "vob", "y4m",
    ]

    /// Folders are searched recursively for video files; files are taken as-is.
    /// Missing paths are skipped.
    public static func expand(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            guard isDirectory.boolValue else { result.append(url); continue }
            let keys: [URLResourceKey] = [.isRegularFileKey, .contentTypeKey]
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
            let files = (enumerator?.allObjects as? [URL] ?? []).filter(isVideo)
            result += files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return result
    }

    static func isVideo(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey]),
              values.isRegularFile == true else { return false }
        if extensions.contains(url.pathExtension.lowercased()) { return true }
        guard let type = values.contentType else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video)
    }
}

public enum HapOutput {
    /// `<name>_HAP.mov` in `folder`, numbered ("… 2.mov") if taken on disk or in `reserved`.
    public static func uniqueURL(for source: URL, format: HapFormat, in folder: URL,
                                 reserved: Set<String>) -> URL {
        let base = source.deletingPathExtension().lastPathComponent + format.fileSuffix
        var candidate = folder.appendingPathComponent(base + ".mov")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) || reserved.contains(candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n).mov")
            n += 1
        }
        return candidate
    }
}
