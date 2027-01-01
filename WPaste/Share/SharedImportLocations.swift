import Foundation

enum SharedImportLocations {
    static let shareExtensionBundleIdentifier = "com.chujianyun.wpaste.share"

    static func mainAppImportsDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appending(path: "WPaste/SharedImports", directoryHint: .isDirectory)
    }

    /// Historical sandbox-container location used before App Group migration.
    static func extensionContainerImportsDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent("Library/Containers/\(shareExtensionBundleIdentifier)/Data/Library/Application Support/WPaste/SharedImports", isDirectory: true)
    }

    /// Directory the running share extension should write new batches into.
    /// The sandboxed extension resolves `applicationSupportDirectory` inside
    /// its own container, which the unsandboxed main app can read and clean.
    static func currentImportsDirectory(fileManager: FileManager = .default) -> URL {
        mainAppImportsDirectory(fileManager: fileManager)
    }

    /// All locations the main app manages for shared import cleanup.
    /// App Group entitlements require a provisioning profile with the current
    /// manual signing setup, so the reliable alternative is cleaning the
    /// extension's sandbox container and the main app's own imports folder.
    static func managedImportDirectories(
        fileManager: FileManager = .default,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        var directories: [URL] = []
        directories.append(extensionContainerImportsDirectory(homeDirectory: homeDirectory))
        directories.append(mainAppImportsDirectory(fileManager: fileManager))
        var seen: Set<String> = []
        return directories.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }
}
