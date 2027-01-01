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
        var failures: [Error] = []
        for directory in directories where fileManager.fileExists(atPath: directory.path) {
            let entries: [URL]
            do {
                entries = try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
                    options: []
                )
            } catch {
                failures.append(error)
                continue
            }
            for entry in entries {
                let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
                let date = values?.contentModificationDate ?? values?.creationDate ?? .distantFuture
                if date < cutoff {
                    do {
                        try fileManager.removeItem(at: entry)
                    } catch {
                        failures.append(error)
                    }
                }
            }
        }
        if !failures.isEmpty { throw CleanupError(errors: failures) }
    }

    func removeAll() throws {
        var failures: [Error] = []
        for directory in directories where fileManager.fileExists(atPath: directory.path) {
            let entries: [URL]
            do {
                entries = try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: nil,
                    options: []
                )
            } catch {
                failures.append(error)
                continue
            }
            for entry in entries {
                do {
                    try fileManager.removeItem(at: entry)
                } catch {
                    failures.append(error)
                }
            }
        }
        if !failures.isEmpty { throw CleanupError(errors: failures) }
    }

    func existingBatchURLs() -> [URL] {
        directories.flatMap { directory in
            (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        }
    }
}
