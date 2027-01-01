import Foundation

/// Manages shared-import batches written by the share extension so clearing
/// history, quitting with clear-on-quit, and retention cleanup also delete the
/// copied chat attachments.
struct SharedImportStore {
    let directories: [URL]
    private let fileManager: FileManager

    init(directories: [URL], fileManager: FileManager = .default) {
        self.directories = directories
        self.fileManager = fileManager
    }

    func cleanup(olderThan cutoff: Date) throws {
        var firstError: Error?
        for directory in directories where fileManager.fileExists(atPath: directory.path) {
            do {
                let entries = try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
                    options: []
                )
                for entry in entries {
                    let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
                    let date = values?.contentModificationDate ?? values?.creationDate ?? .distantFuture
                    if date < cutoff {
                        try fileManager.removeItem(at: entry)
                    }
                }
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
    }

    func removeAll() throws {
        var firstError: Error?
        for directory in directories where fileManager.fileExists(atPath: directory.path) {
            do {
                let entries = try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: nil,
                    options: []
                )
                for entry in entries {
                    try fileManager.removeItem(at: entry)
                }
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
    }

    func existingBatchURLs() -> [URL] {
        directories.flatMap { directory in
            (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        }
    }
}
