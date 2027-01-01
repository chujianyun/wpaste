import AppKit
import Foundation
import Testing
@testable import WPaste

@MainActor
struct IsolationCheckTests {
    @Test func testHostUsesIsolatedPreferencesAndApplicationSupport() {
        #expect(AppRuntimeEnvironment.isRunningTests)
        #expect(ProcessInfo.processInfo.environment["WPASTE_TEST_ISOLATION"] == "1")
        #expect(NSHomeDirectory().hasPrefix("/tmp/wpaste-tests-home"))
        let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #expect(applicationSupport.path.hasPrefix("/tmp/wpaste-tests-home"))
    }

    @Test func testHostUsesInactiveExportProtectionReaderInsteadOfGeneralPasteboard() {
        #expect(AppRuntimeEnvironment.isRunningTests)
        let testHostReader = AppModel.defaultExportProtectionReader(isTestHost: true)
        #expect(testHostReader.isInactive)
        let missingDirectory = URL(fileURLWithPath: "/tmp/wpaste-tests-home/nonexistent-export-dir")
        #expect(testHostReader.read(missingDirectory).isEmpty)
        let productionReader = AppModel.defaultExportProtectionReader(isTestHost: false)
        #expect(!productionReader.isInactive)
    }

    @Test func testHostDefaultsNeverUseProductionGeneralPasteboard() throws {
        #expect(AppRuntimeEnvironment.isRunningTests)
        let testMonitorPasteboard = AppModel.defaultMonitorPasteboard(isTestHost: true)
        let inactiveClient = try #require(testMonitorPasteboard as? InactivePasteboardClient)
        #expect(inactiveClient.isInactive)
        #expect(testMonitorPasteboard.changeCount == 0)
        #expect(testMonitorPasteboard.snapshot() == nil)

        let testWriter = AppModel.defaultPasteboardWriter(
            isTestHost: true,
            exportDirectory: URL(fileURLWithPath: "/tmp/wpaste-tests-home/never-created")
        )
        let inactiveWriter = try #require(testWriter as? InactivePasteboardWriter)
        #expect(inactiveWriter.isInactive)
        #expect(!inactiveWriter.write(.text("never-touches-general-pasteboard"), asPlainText: false))
    }

    @Test func pasteboardExportProtectionReaderUsesSuppliedPasteboardAndSkipsMissingDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let keepURL = root.appending(path: "keep.png")
        try Data([1, 2, 3]).write(to: keepURL)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([keepURL as NSURL]))
        let reader = ProtectedExportFileNamesReader.pasteboardReader(pasteboard: pasteboard)
        #expect(reader.read(root) == ["keep.png"])
        // An absent export folder must return before reading the pasteboard.
        let missing = root.appending(path: "missing", directoryHint: .isDirectory)
        #expect(reader.read(missing).isEmpty)
    }

    @Test func filePreferencesStoreRoundTripsValuesInsideRoot() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "wpaste-file-prefs-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Preferences.plist")
        let store = FilePreferencesStore(url: url)
        store.set(Data([1, 2, 3]), forKey: "data")
        store.set(true, forKey: "flag")
        store.set("value", forKey: "string")

        let reloaded = FilePreferencesStore(url: url)
        #expect(reloaded.data(forKey: "data") == Data([1, 2, 3]))
        #expect(reloaded.bool(forKey: "flag"))
        #expect(reloaded.string(forKey: "string") == "value")

        reloaded.removeObject(forKey: "flag")
        #expect(!FilePreferencesStore(url: url).bool(forKey: "flag"))
    }
}
