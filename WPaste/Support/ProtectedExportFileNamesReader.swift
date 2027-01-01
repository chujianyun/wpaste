import AppKit
import Foundation

/// Supplies the names of exported image files currently referenced by the
/// system pasteboard so history maintenance does not delete a file that the
/// active clipboard entry still points to. Test hosts use `.inactive` and
/// never read the real general pasteboard.
struct ProtectedExportFileNamesReader {
    let isInactive: Bool
    let read: (URL) -> Set<String>

    init(isInactive: Bool = false, read: @escaping (URL) -> Set<String>) {
        self.isInactive = isInactive
        self.read = read
    }

    static var inactive: ProtectedExportFileNamesReader {
        ProtectedExportFileNamesReader(isInactive: true) { _ in [] }
    }

    static func pasteboardReader(pasteboard: NSPasteboard? = nil) -> ProtectedExportFileNamesReader {
        ProtectedExportFileNamesReader(isInactive: false) { directory in
            let root = directory.standardizedFileURL
            // Do not touch the pasteboard at all when there is no export folder.
            guard FileManager.default.fileExists(atPath: root.path) else { return [] }
            let pasteboard = pasteboard ?? .general
            let urls = (pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL]) ?? []
            return Set(urls.compactMap { url -> String? in
                let standardized = url.standardizedFileURL
                guard standardized.deletingLastPathComponent().path == root.path else { return nil }
                return standardized.lastPathComponent
            })
        }
    }
}
