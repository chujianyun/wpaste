import Foundation

/// Manages temporary PNGs exported for pasting image items so they remain
/// available for the pending paste but can be cleaned up later.
struct PastedImageExportStore {
    static var defaultDirectory: URL {
        FileManager.default.temporaryDirectory
            .appending(path: "WPaste/PastedImages", directoryHint: .isDirectory)
    }

    let directory: URL
    private let fileManager: FileManager

    init(directory: URL = PastedImageExportStore.defaultDirectory, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    /// Removes exported files whose modification date is older than `maxAge`.
    /// Files named in `preserving` (for example, the image currently referenced
    /// by the system pasteboard) are kept. All other deletions are still
    /// attempted after a failure.
    func cleanup(
        olderThan maxAge: TimeInterval,
        preserving: Set<String> = [],
        now: Date = .now
    ) throws {
        guard fileManager.fileExists(atPath: directory.path) else { return }
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        let cutoff = now.addingTimeInterval(-maxAge)
        var failures: [Error] = []
        for url in urls where !preserving.contains(url.lastPathComponent) {
            do {
                let values = try url.resourceValues(forKeys: [.contentModificationDateKey])
                let modified = values.contentModificationDate ?? .distantPast
                if modified < cutoff {
                    try fileManager.removeItem(at: url)
                }
            } catch {
                failures.append(error)
            }
        }
        if !failures.isEmpty { throw CleanupError(errors: failures) }
    }

    /// Removes exported files older than `gracePeriod` relative to `now`.
    /// Passing zero removes every exported file except preserved names.
    func removeAll(
        keepingNewerThan gracePeriod: TimeInterval = 0,
        preserving: Set<String> = [],
        now: Date = .now
    ) throws {
        if gracePeriod > 0 {
            try cleanup(olderThan: gracePeriod, preserving: preserving, now: now)
            return
        }
        guard fileManager.fileExists(atPath: directory.path) else { return }
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        )
        var failures: [Error] = []
        for url in urls where !preserving.contains(url.lastPathComponent) {
            do {
                try fileManager.removeItem(at: url)
            } catch {
                failures.append(error)
            }
        }
        if !failures.isEmpty { throw CleanupError(errors: failures) }
    }
}
