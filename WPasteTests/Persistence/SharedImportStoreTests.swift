import Foundation
import Testing
@testable import WPaste

struct SharedImportStoreTests {
    @Test func cleanupRemovesOnlyBatchesOlderThanCutoffAcrossDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let firstDirectory = root.appending(path: "first", directoryHint: .isDirectory)
        let secondDirectory = root.appending(path: "second", directoryHint: .isDirectory)
        let oldBatch = firstDirectory.appending(path: "old-batch", directoryHint: .isDirectory)
        let newBatch = secondDirectory.appending(path: "new-batch", directoryHint: .isDirectory)
        for directory in [oldBatch, newBatch] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("attachment".utf8).write(to: directory.appending(path: "file.txt"))
        }
        let oldDate = Date(timeIntervalSinceNow: -10 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldBatch.path)
        let store = SharedImportStore(directories: [firstDirectory, secondDirectory])

        try store.cleanup(olderThan: Date(timeIntervalSinceNow: -86_400))

        #expect(!FileManager.default.fileExists(atPath: oldBatch.path))
        #expect(FileManager.default.fileExists(atPath: newBatch.path))
    }

    @Test func removeAllClearsEveryManagedDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "first", directoryHint: .isDirectory)
        let second = root.appending(path: "second", directoryHint: .isDirectory)
        for directory in [first, second] {
            try FileManager.default.createDirectory(at: directory.appending(path: "batch"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: directory.appending(path: "batch/file.txt"))
        }
        let store = SharedImportStore(directories: [first, second])

        try store.removeAll()

        #expect(try FileManager.default.contentsOfDirectory(atPath: first.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.path).isEmpty)
        #expect(store.existingBatchURLs().isEmpty)
    }

    @Test func extensionContainerPathMatchesSandboxContainerLayout() {
        let home = URL(fileURLWithPath: "/tmp/fake-home", isDirectory: true)
        let url = SharedImportLocations.extensionContainerImportsDirectory(homeDirectory: home)
        #expect(url.path == "/tmp/fake-home/Library/Containers/com.chujianyun.wpaste.share/Data/Library/Application Support/WPaste/SharedImports")
    }

    @Test func pastedImageExportStoreCleansOldFilesAndAllFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = root.appending(path: "old.png")
        let fresh = root.appending(path: "fresh.png")
        try Data("old".utf8).write(to: old)
        try Data("fresh".utf8).write(to: fresh)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
            ofItemAtPath: old.path
        )
        let store = PastedImageExportStore(directory: root)

        try store.cleanup(olderThan: 86_400)

        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))

        try store.removeAll()

        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func removeAllContinuesWithOtherDirectoriesAfterPermissionFailure() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let locked = root.appending(path: "locked", directoryHint: .isDirectory)
        let writable = root.appending(path: "writable", directoryHint: .isDirectory)
        for directory in [locked, writable] {
            try FileManager.default.createDirectory(at: directory.appending(path: "batch"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: directory.appending(path: "batch/file.txt"))
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let store = SharedImportStore(directories: [locked, writable])

        #expect(throws: CleanupError.self) {
            try store.removeAll()
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: writable.path).isEmpty)
        #expect(!(try FileManager.default.contentsOfDirectory(atPath: locked.path)).isEmpty)
    }

    @Test func pastedImageExportPreservesProtectedFilesAndReportsFailures() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let keep = root.appending(path: "keep.png")
        let old = root.appending(path: "old.png")
        let fresh = root.appending(path: "fresh.png")
        for url in [keep, old, fresh] { try Data("x".utf8).write(to: url) }
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
            ofItemAtPath: old.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
            ofItemAtPath: keep.path
        )
        let store = PastedImageExportStore(directory: root)

        try store.cleanup(olderThan: 86_400, preserving: ["keep.png"])

        #expect(FileManager.default.fileExists(atPath: keep.path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))

        try store.removeAll(preserving: ["keep.png"])

        #expect(FileManager.default.fileExists(atPath: keep.path))
        #expect(!FileManager.default.fileExists(atPath: fresh.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        #expect(throws: CleanupError.self) {
            try store.removeAll()
        }
    }
}
