import Foundation
import Testing
@testable import WPaste

struct IsolationCheckTests {
    @Test func testHostUsesIsolatedPreferencesAndApplicationSupport() {
        #expect(AppRuntimeEnvironment.isRunningTests)
        #expect(ProcessInfo.processInfo.environment["WPASTE_TEST_ISOLATION"] == "1")
        #expect(NSHomeDirectory().hasPrefix("/tmp/wpaste-tests-home"))
        let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #expect(applicationSupport.path.hasPrefix("/tmp/wpaste-tests-home"))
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
