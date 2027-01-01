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
    func cleanup(olderThan maxAge: TimeInterval, now: Date = .now) throws {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = now.addingTimeInterval(-maxAge)
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let modified = values?.contentModificationDate ?? .distantPast
            if modified < cutoff {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    /// Removes exported files older than `gracePeriod` relative to `now`.
    /// Passing zero removes every exported file.
    func removeAll(keepingNewerThan gracePeriod: TimeInterval = 0, now: Date = .now) throws {
        if gracePeriod <= 0 {
            guard let urls = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            ) else { return }
            for url in urls {
                try? fileManager.removeItem(at: url)
            }
            return
        }
        try cleanup(olderThan: gracePeriod, now: now)
    }
}
