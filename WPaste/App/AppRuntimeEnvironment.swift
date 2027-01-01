import Foundation

enum AppRuntimeEnvironment {
    /// Optional directory override used by isolated real-app verification so
    /// preferences and shared-import/export folders never touch the user's
    /// real home. Production launches do not set this variable.
    static var storageRootOverride: URL? {
        guard let path = ProcessInfo.processInfo.environment["WPASTE_STORAGE_ROOT"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// True when running inside an `xcodebuild test` host. Used as defense in
    /// depth so an accidental default `AppModel()` during tests can never open
    /// the user's real preferences, database, images, or shared imports.
    static var isRunningTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        if environment["WPASTE_TEST_ISOLATION"] == "1" { return true }
        if environment["XCTestConfigurationFilePath"] != nil { return true }
        if environment["XCInjectBundleInto"] != nil { return true }
        if environment.keys.contains(where: { $0.hasPrefix("XCTest") || $0.hasPrefix("XCInject") }) { return true }
        if NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTestObservationCenter") != nil { return true }
        if ProcessInfo.processInfo.arguments.contains(where: { $0.contains(".xctest") }) { return true }
        return false
    }
}
