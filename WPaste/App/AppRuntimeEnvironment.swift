import Foundation

enum AppRuntimeEnvironment {
    /// Optional directory override used only by DEBUG builds for isolated
    /// real-app verification. Release builds never honor test environment
    /// variables, so production behavior cannot be redirected accidentally.
    static var storageRootOverride: URL? {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["WPASTE_STORAGE_ROOT"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
        #else
        return nil
        #endif
    }

    /// True when running inside an `xcodebuild test` host (DEBUG/test builds
    /// only). Release builds always run the production path.
    static var isRunningTests: Bool {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["WPASTE_TEST_ISOLATION"] == "1" { return true }
        if environment["XCTestConfigurationFilePath"] != nil { return true }
        if environment["XCInjectBundleInto"] != nil { return true }
        if environment.keys.contains(where: { $0.hasPrefix("XCTest") || $0.hasPrefix("XCInject") }) { return true }
        if NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTestObservationCenter") != nil { return true }
        if ProcessInfo.processInfo.arguments.contains(where: { $0.contains(".xctest") }) { return true }
        return false
        #else
        return false
        #endif
    }
}
