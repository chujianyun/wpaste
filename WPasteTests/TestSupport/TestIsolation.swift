import Foundation
@testable import WPaste

@MainActor
final class TestLoginItem: LoginItemControlling {
    var isEnabled: Bool = false
    private(set) var setEnabledCalls: [Bool] = []

    func setEnabled(_ enabled: Bool) throws {
        setEnabledCalls.append(enabled)
        isEnabled = enabled
    }
}

@MainActor
final class SpyPasteboardWriter: PasteboardWriting {
    struct WriteCall: Equatable {
        let payload: ClipboardPayload
        let asPlainText: Bool
    }

    var writes: [WriteCall] = []
    var result = true

    func write(_ payload: ClipboardPayload, asPlainText: Bool) -> Bool {
        writes.append(WriteCall(payload: payload, asPlainText: asPlainText))
        return result
    }
}

@MainActor
final class SpyAccessibility: AccessibilityControlling {
    var isTrusted: Bool = true
    var requestCount = 0
    var sendCount = 0
    var sendResult = true

    func requestPermission() { requestCount += 1 }

    func sendPasteCommand() -> Bool {
        sendCount += 1
        return sendResult
    }
}

@MainActor
enum TestIsolation {
    static func makePreferences() -> InMemoryPreferences { InMemoryPreferences() }

    static func makePersistence() -> SettingsPersistence {
        SettingsPersistence(defaults: InMemoryPreferences())
    }

    static func makeShortcutPersistence() -> ShortcutPersistence {
        ShortcutPersistence(defaults: InMemoryPreferences())
    }

    static func makeOnboardingStore(acknowledged: Bool = true) -> OnboardingStateStore {
        let store = OnboardingStateStore(defaults: InMemoryPreferences())
        if acknowledged { store.acknowledge() }
        return store
    }

    static func makeTempDirectory(prefix: String = "wpaste-tests") -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func makeInMemoryRepository(root: URL? = nil) throws -> HistoryRepository {
        if let root {
            return try HistoryRepository.inMemory(imageFileStore: ImageFileStore(rootDirectory: root))
        }
        return try HistoryRepository.inMemory()
    }

    static func makeShortcutManager() -> ShortcutManager {
        ShortcutManager(registrar: InactiveShortcutRegistrar(), notificationCenter: NotificationCenter())
    }

    static func makeAppModel(
        settings: AppSettings = .default,
        repository: HistoryRepository? = nil,
        root: URL? = nil,
        shortcutManager: ShortcutManager? = nil,
        settingsPersistence: SettingsPersistence? = nil,
        shortcutPersistence: ShortcutPersistence? = nil,
        onboardingStateStore: OnboardingStateStore? = nil,
        loginItem: LoginItemControlling? = nil,
        linkPreviewService: LinkPreviewService? = nil,
        sharedImportStore: SharedImportStore? = nil,
        pastedImageExportDirectory: URL? = nil,
        pasteboardWriter: PasteboardWriting? = nil,
        accessibility: AccessibilityControlling? = nil,
        exportProtectionReader: ProtectedExportFileNamesReader? = nil,
        startsMonitoring: Bool = false,
        runsMaintenance: Bool = false,
        presentsOnboarding: Bool = false,
        observesTermination: Bool = false,
        startupDelay: Duration = .zero
    ) throws -> AppModel {
        let base = root ?? makeTempDirectory()
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let repo = try repository ?? makeInMemoryRepository(root: base)
        let imports = sharedImportStore ?? SharedImportStore(directories: [base.appending(path: "SharedImports", directoryHint: .isDirectory)])
        return AppModel(
            settings: settings,
            shortcutManager: shortcutManager ?? makeShortcutManager(),
            repository: repo,
            settingsPersistence: settingsPersistence ?? makePersistence(),
            shortcutPersistence: shortcutPersistence ?? makeShortcutPersistence(),
            onboardingStateStore: onboardingStateStore ?? makeOnboardingStore(),
            loginItem: loginItem ?? TestLoginItem(),
            linkPreviewService: linkPreviewService ?? LinkPreviewService(fetchMetadata: { _ in nil }),
            sharedImportStore: imports,
            pastedImageExportDirectory: pastedImageExportDirectory ?? base.appending(path: "PastedImages", directoryHint: .isDirectory),
            pasteboardWriter: pasteboardWriter,
            accessibility: accessibility,
            exportProtectionReader: exportProtectionReader,
            startsMonitoring: startsMonitoring,
            runsMaintenance: runsMaintenance,
            presentsOnboarding: presentsOnboarding,
            observesTermination: observesTermination,
            startupDelay: startupDelay
        )
    }
}
