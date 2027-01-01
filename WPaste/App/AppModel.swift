import AppKit
import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class AppModel {
    var settings: AppSettings
    var userNotice: String?
    let repository: HistoryRepository?
    private(set) var monitor: ClipboardMonitor?
    private let overlay = OverlayWindowController()
    private let shortcutManager: ShortcutManager
    private let shortcutPersistence: ShortcutPersistence
    private let frontmostApplication = FrontmostApplicationClient()
    private let settingsPersistence: SettingsPersistence
    private let loginItem: LoginItemControlling
    private let linkPreviewService: LinkPreviewService
    private let onboardingWindow: OnboardingWindowController
    private let settingsWindow = SettingsWindowController()
    private let feedbackWindow = FeedbackWindowController()
    private let sharedImportStore: SharedImportStore
    private let pastedImageExportDirectory: URL
    private let pasteboardWriter: PasteboardWriting
    private let accessibility: AccessibilityControlling
    private let repositoryError: Error?
    private let exportProtectionReader: ProtectedExportFileNamesReader
    private var pasteTarget: ApplicationTargeting?
    private var maintenanceTask: Task<Void, Never>?
    private var startupTask: Task<Void, Never>?
    private var startupGeneration = 0
    private var terminationObserver: NSObjectProtocol?
    @ObservationIgnored private var noticeDismissalTask: Task<Void, Never>?
    @ObservationIgnored private var isReadyForPresentation = false
    private var pendingNotice: String?
    private var pendingNoticeDuration: Duration = .seconds(3)
    private let startupDelay: Duration
    private let monitoringEnabled: Bool
    private let maintenanceEnabled: Bool
    private let onboardingPresentationEnabled: Bool
    private let terminationObservationEnabled: Bool
    private var hasStopped = false

    // Keep permission prompt state for the app session, across history selections.
    @ObservationIgnored private lazy var pasteCoordinator = PasteCoordinator(
        pasteboard: pasteboardWriter,
        accessibility: accessibility,
        closeOverlay: { [weak self] in self?.overlay.hide() },
        suppressWrite: { [weak self] fingerprints, date in
            self?.monitor?.suppressNextWrite(fingerprints: fingerprints, until: date)
        }
    )

    init(
        settings: AppSettings? = nil,
        shortcutManager: ShortcutManager? = nil,
        repository: HistoryRepository? = nil,
        repositoryProvider: (() throws -> HistoryRepository)? = nil,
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
        startsMonitoring: Bool? = nil,
        runsMaintenance: Bool? = nil,
        presentsOnboarding: Bool? = nil,
        observesTermination: Bool? = nil,
        startupDelay: Duration? = nil
    ) {
        let isTestHost = AppRuntimeEnvironment.isRunningTests
        let effectiveMonitoring = startsMonitoring ?? !isTestHost
        let effectiveMaintenance = runsMaintenance ?? !isTestHost
        let effectiveOnboarding = presentsOnboarding ?? !isTestHost
        let effectiveTermination = observesTermination ?? !isTestHost
        self.monitoringEnabled = effectiveMonitoring
        self.maintenanceEnabled = effectiveMaintenance
        self.onboardingPresentationEnabled = effectiveOnboarding
        self.terminationObservationEnabled = effectiveTermination
        self.startupDelay = startupDelay ?? (isTestHost ? .zero : .milliseconds(180))

        let defaultStore: PreferencesStore
        if isTestHost {
            defaultStore = InMemoryPreferences()
        } else if let storageRoot = AppRuntimeEnvironment.storageRootOverride {
            defaultStore = FilePreferencesStore(url: storageRoot.appending(path: "Preferences.plist"))
        } else {
            defaultStore = UserDefaults.standard
        }
        let persistence = settingsPersistence ?? SettingsPersistence(defaults: defaultStore)
        self.settingsPersistence = persistence
        self.settings = settings ?? persistence.load()
        self.shortcutPersistence = shortcutPersistence ?? ShortcutPersistence(defaults: defaultStore)

        if let shortcutManager {
            self.shortcutManager = shortcutManager
        } else if isTestHost {
            self.shortcutManager = ShortcutManager(registrar: InactiveShortcutRegistrar(), notificationCenter: NotificationCenter())
        } else {
            self.shortcutManager = ShortcutManager()
        }
        self.loginItem = loginItem ?? (isTestHost ? InactiveLoginItem() : LoginItemClient())
        self.linkPreviewService = linkPreviewService ?? LinkPreviewService()
        let onboardingStore = onboardingStateStore ?? OnboardingStateStore(defaults: defaultStore)
        self.onboardingWindow = OnboardingWindowController(stateStore: onboardingStore)

        let testRoot: URL? = isTestHost
            ? FileManager.default.temporaryDirectory.appending(path: "WPasteTestHost-\(UUID().uuidString)", directoryHint: .isDirectory)
            : nil
        let exportDirectory = pastedImageExportDirectory
            ?? testRoot?.appending(path: "PastedImages", directoryHint: .isDirectory)
            ?? AppRuntimeEnvironment.storageRootOverride?.appending(path: "PastedImages", directoryHint: .isDirectory)
            ?? PastedImageExportStore.defaultDirectory
        self.pastedImageExportDirectory = exportDirectory
        self.pasteboardWriter = pasteboardWriter
            ?? Self.defaultPasteboardWriter(isTestHost: isTestHost, exportDirectory: exportDirectory)
        self.accessibility = accessibility ?? SystemAccessibilityClient()
        self.exportProtectionReader = exportProtectionReader
            ?? Self.defaultExportProtectionReader(isTestHost: isTestHost)

        if let sharedImportStore {
            self.sharedImportStore = sharedImportStore
        } else if let testRoot {
            self.sharedImportStore = SharedImportStore(directories: [testRoot.appending(path: "SharedImports", directoryHint: .isDirectory)])
        } else if let storageRoot = AppRuntimeEnvironment.storageRootOverride {
            self.sharedImportStore = SharedImportStore(directories: [
                storageRoot.appendingPathComponent("Library/Containers/\(SharedImportLocations.shareExtensionBundleIdentifier)/Data/Library/Application Support/WPaste/SharedImports", isDirectory: true),
                storageRoot.appendingPathComponent("Library/Application Support/WPaste/SharedImports", isDirectory: true)
            ])
        } else {
            self.sharedImportStore = SharedImportStore(directories: SharedImportLocations.managedImportDirectories())
        }

        var loadedRepository: HistoryRepository?
        var loadError: Error?
        if let repository {
            loadedRepository = repository
        } else {
            do {
                if let repositoryProvider {
                    loadedRepository = try repositoryProvider()
                } else if isTestHost {
                    let root = testRoot ?? FileManager.default.temporaryDirectory.appending(path: "WPasteTestHost-\(UUID().uuidString)", directoryHint: .isDirectory)
                    loadedRepository = try HistoryRepository.inMemory(imageFileStore: ImageFileStore(rootDirectory: root))
                } else {
                    loadedRepository = try HistoryRepository()
                }
            } catch {
                loadError = error
            }
        }
        self.repository = loadedRepository
        self.repositoryError = loadError
        self.monitor = nil
        self.userNotice = nil

        if let loadedRepository {
            let errorHandler: (Error) -> Void = { [weak self] error in
                self?.showNotice("剪贴板记录失败：\(error.localizedDescription)")
            }
            self.monitor = ClipboardMonitor(
                pasteboard: Self.defaultMonitorPasteboard(isTestHost: isTestHost),
                repository: loadedRepository,
                settings: { [weak self] in self?.settings ?? .default },
                sourceTracker: isTestHost ? nil : WorkspaceClipboardSourceTracker(),
                errorHandler: errorHandler
            )
        }
        if let loadError {
            let message = "无法打开历史数据库：\(loadError.localizedDescription)"
            self.userNotice = message
            self.pendingNotice = message
            self.pendingNoticeDuration = .seconds(5)
        }

        for (action, shortcut) in self.shortcutPersistence.load() {
            _ = self.shortcutManager.update(action, to: shortcut)
        }
        self.shortcutManager.onAction = { [weak self] action in
            switch action {
            case .showHistory: self?.showHistory()
            default: break
            }
        }
        if effectiveTermination {
            installTerminationObserver()
        }
        scheduleStartup()
    }

    static func defaultExportProtectionReader(isTestHost: Bool) -> ProtectedExportFileNamesReader {
        isTestHost ? .inactive : .pasteboardReader()
    }

    static func defaultMonitorPasteboard(isTestHost: Bool) -> PasteboardReading {
        if isTestHost { return InactivePasteboardClient() }
        return SystemPasteboardClient()
    }

    static func defaultPasteboardWriter(isTestHost: Bool, exportDirectory: URL) -> PasteboardWriting {
        if isTestHost { return InactivePasteboardWriter() }
        return SystemPasteboardWriter(imageExportDirectory: exportDirectory)
    }

    private func scheduleStartup() {
        startupGeneration += 1
        let generation = startupGeneration
        let delay = startupDelay
        startupTask?.cancel()
        startupTask = Task { @MainActor [weak self] in
            if delay > .zero {
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    // Cancellation must terminate this startup generation, not
                    // fall through to finishStartup after stop()/start().
                    return
                }
            }
            guard let self,
                  !Task.isCancelled,
                  !self.hasStopped,
                  self.startupGeneration == generation else { return }
            self.finishStartup()
        }
    }

    /// Runs startup work only after the SwiftUI scene graph has had time to
    /// finish launching. Creating NSHostingController/HUD views synchronously
    /// from AppModel.init triggers an AttributeGraph precondition failure.
    private func finishStartup() {
        guard !hasStopped, !isReadyForPresentation else { return }
        isReadyForPresentation = true
        if monitoringEnabled { monitor?.start() }
        if let pendingNotice {
            let message = pendingNotice
            let duration = pendingNoticeDuration
            self.pendingNotice = nil
            presentNotice(message, duration: duration)
        } else if let existing = userNotice {
            presentNotice(existing, duration: .seconds(4))
        }
        if maintenanceEnabled { startMaintenance() }
        if onboardingPresentationEnabled { onboardingWindow.showIfNeeded() }
    }

    func start() {
        if hasStopped || !isReadyForPresentation {
            hasStopped = false
            if terminationObservationEnabled, terminationObserver == nil { installTerminationObserver() }
            scheduleStartup()
        } else {
            monitor?.start()
        }
    }

    func stop() {
        guard !hasStopped else { return }
        hasStopped = true
        isReadyForPresentation = false
        pendingNotice = nil
        startupGeneration += 1
        startupTask?.cancel()
        startupTask = nil
        monitor?.stop()
        maintenanceTask?.cancel()
        maintenanceTask = nil
        noticeDismissalTask?.cancel()
        noticeDismissalTask = nil
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
            self.terminationObserver = nil
        }
        if settings.clearHistoryOnQuit { clearHistory() }
        overlay.hide()
        overlay.hideToast()
    }

    /// Called from the menu bar toggle and directly persisted so pausing
    /// recording takes effect across launches even before Settings is opened.
    func setRecordingPaused(_ paused: Bool) {
        guard settings.recordingPaused != paused else { return }
        settings.recordingPaused = paused
        persistSettings()
    }

    func persistSettings() {
        do {
            try settingsPersistence.save(settings)
            if loginItem.isEnabled != settings.launchAtLogin {
                try loginItem.setEnabled(settings.launchAtLogin)
            }
        } catch {
            showNotice("设置保存失败：\(error.localizedDescription)")
        }
    }

    func clearHistory() {
        var failures: [String] = []
        do {
            try repository?.clear()
        } catch {
            failures.append("历史记录或图片：\(error.localizedDescription)")
        }
        do {
            try repository?.removeOrphanImages()
        } catch {
            failures.append("残留图片：\(error.localizedDescription)")
        }
        do {
            try sharedImportStore.removeAll()
        } catch {
            failures.append("分享附件：\(error.localizedDescription)")
        }
        do {
            try PastedImageExportStore(directory: pastedImageExportDirectory)
                .removeAll(preserving: clipboardProtectedExportFileNames())
        } catch {
            failures.append("临时导出：\(error.localizedDescription)")
        }
        if !failures.isEmpty {
            showNotice("清空历史部分失败：" + failures.joined(separator: "；"), duration: .seconds(4))
        }
    }

    /// Export files currently referenced by the system pasteboard stay alive
    /// until the clipboard moves on, so clearing history does not leave a
    /// dangling file URL in the active clipboard.
    private func clipboardProtectedExportFileNames() -> Set<String> {
        exportProtectionReader.read(pastedImageExportDirectory)
    }

    func clearPreviewCache() {
        linkPreviewService.clearCache()
        showNotice("预览缓存已清理")
    }

    func resetShortcuts() {
        shortcutManager.resetDefaults()
        do {
            try shortcutPersistence.save(shortcutManager.shortcuts)
            clearNotice()
        } catch {
            showNotice("快捷键保存失败：\(error.localizedDescription)")
        }
    }

    func updateShortcut(_ action: ShortcutAction, to shortcut: Shortcut) {
        switch shortcutManager.update(action, to: shortcut) {
        case .success:
            do {
                try shortcutPersistence.save(shortcutManager.shortcuts)
                clearNotice()
            } catch {
                showNotice("快捷键保存失败：\(error.localizedDescription)")
            }
        case let .internalConflict(conflict):
            showNotice("快捷键与 \(conflict.rawValue) 冲突")
        case .registrationFailed:
            showNotice("系统无法注册该快捷键，已保留原设置")
        case .invalidShortcut:
            if action == .quickPaste {
                showNotice("快速粘贴快捷键需使用 1–9 数字键")
            } else {
                showNotice("快捷键需包含修饰键和普通按键")
            }
        }
    }

    func shortcutDescription(_ action: ShortcutAction) -> String {
        guard let shortcut = shortcutManager.shortcuts[action] else { return "—" }
        var result = ""
        if shortcut.modifiers.contains(.control) { result += "⌃" }
        if shortcut.modifiers.contains(.option) { result += "⌥" }
        if shortcut.modifiers.contains(.shift) { result += "⇧" }
        if shortcut.modifiers.contains(.command) { result += "⌘" }
        if action == .quickPaste {
            result += "1…9"
        } else {
            result += ShortcutKeyMap.displayName(for: shortcut.keyCode)
        }
        return result
    }

    func shortcut(for action: ShortcutAction) -> Shortcut? {
        shortcutManager.shortcuts[action]
    }

    func showHistory() {
        if overlay.isVisible {
            overlay.hide()
            return
        }
        guard let repository else {
            let message = repositoryError.map { "无法打开历史数据库：\($0.localizedDescription)" } ?? "无法打开历史数据库"
            showNotice(message)
            return
        }
        pasteTarget = frontmostApplication.capture()
        let history = HistoryStore(repository: repository)
        let pinboards = PinboardStore(repository: repository)
        let linkPreviewsEnabled = settings.linkPreviewsEnabled
        let shortcutBindings = shortcutManager.shortcuts
        overlay.show(hideFromScreenCapture: settings.hideDuringScreenSharing) { [weak self] in
            HistoryOverlayView(
                history: history,
                pinboards: pinboards,
                linkPreviewsEnabled: linkPreviewsEnabled,
                linkPreviewService: self?.linkPreviewService,
                shortcutBindings: shortcutBindings,
                onPaste: { item, plainText in self?.paste(item, plainText: plainText) },
                onClose: { self?.overlay.hide() },
                onOpenSettings: { self?.showSettings() },
                onCopyOnly: { item in self?.copy(item) },
                onOpenFeedback: { self?.showFeedback() },
                onModalPresentationChange: { presented in self?.overlay.setModalPresented(presented) }
            )
        }
    }

    func showSettings() {
        overlay.hide()
        settingsWindow.show(model: self)
    }

    func showFeedback() {
        let screenshot = FeedbackWindowCapture.captureKeyWindow()
        overlay.hide()
        feedbackWindow.show(
            siteId: "wpaste",
            initialScreenshot: screenshot,
            meta: [
                "recordingPaused": settings.recordingPaused ? "true" : "false",
            ],
            onSubmitted: { [weak self] fbId, savedContact in
                let base = fbId.map { "感谢反馈！已收到（编号 #\($0)）" } ?? "感谢反馈，我们已收到！"
                self?.showNotice(savedContact ? "\(base)，联系方式已记住，下次无需重复填写" : base)
            }
        )
    }

    /// Right-click "复制" must only write the clipboard, never auto-paste.
    func copy(_ item: ClipboardItem) {
        finishPaste(item: item, mode: .copyOnly(plainText: settings.defaultPlainText))
    }

    func paste(_ item: ClipboardItem, plainText: Bool) {
        let mode: PasteMode = settings.defaultPasteBehavior == .automatic
            ? .automatic(plainText: plainText || settings.defaultPlainText)
            : .copyOnly(plainText: plainText || settings.defaultPlainText)
        finishPaste(item: item, mode: mode)
    }

    private func finishPaste(item: ClipboardItem, mode: PasteMode) {
        let result = pasteCoordinator.paste(item: item, mode: mode, target: pasteTarget)
        Logger(subsystem: "com.chujianyun.wpaste", category: "Paste")
            .notice("Paste result: \(String(describing: result), privacy: .public)")
        if result != .unavailable {
            do {
                _ = try repository?.touch(id: item.id)
            } catch {
                Logger(subsystem: "com.chujianyun.wpaste", category: "Paste")
                    .error("Failed to update lastUsedAt: \(error.localizedDescription, privacy: .public)")
            }
        }
        if settings.soundEnabled, result == .pasted || result == .copied {
            NSSound(named: "Tink")?.play()
        }
        switch result {
        case .pasted:
            clearNotice()
        case .copied:
            showNotice("已复制到剪贴板")
        case let .copiedOnly(reason):
            showNotice(fallbackMessage(for: reason))
        case .unavailable:
            let reason = item.payload.unavailableReason() ?? "内容不可用，未更改剪贴板"
            showNotice(reason)
        }
    }

    private func fallbackMessage(for reason: PasteFallbackReason) -> String {
        switch reason {
        case .accessibilityPermissionMissing: "需要辅助功能权限；内容已复制到剪贴板"
        case .targetUnavailable: "原应用已退出；内容已复制到剪贴板"
        case .activationFailed: "无法恢复原应用；内容已复制到剪贴板"
        case .keyEventFailed: "无法发送粘贴按键；内容已复制到剪贴板"
        }
    }

    func handleWillTerminate() {
        stop()
    }

    private func installTerminationObserver() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillTerminate()
            }
        }
    }

    private func showNotice(_ message: String, duration: Duration = .seconds(3)) {
        userNotice = message
        guard isReadyForPresentation else {
            pendingNotice = message
            pendingNoticeDuration = duration
            return
        }
        presentNotice(message, duration: duration)
    }

    private func presentNotice(_ message: String, duration: Duration) {
        overlay.showToast(message, duration: duration)
        noticeDismissalTask?.cancel()
        noticeDismissalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            if self?.userNotice == message {
                self?.userNotice = nil
            }
        }
    }

    private func clearNotice() {
        noticeDismissalTask?.cancel()
        noticeDismissalTask = nil
        pendingNotice = nil
        userNotice = nil
        overlay.hideToast()
    }

    private func startMaintenance() {
        runMaintenanceNow()
        maintenanceTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(3_600))
                } catch {
                    // stop() cancels this task; cancellation must end the
                    // loop without running one more maintenance pass.
                    return
                }
                guard let self, !Task.isCancelled else { return }
                self.runMaintenanceNow()
            }
        }
    }

    private func runMaintenanceNow() {
        var failures: [String] = []
        do {
            _ = try repository?.cleanExpired(retention: settings.retention)
        } catch {
            failures.append("过期历史：\(error.localizedDescription)")
        }
        do {
            try repository?.removeOrphanImages()
        } catch {
            failures.append("残留图片：\(error.localizedDescription)")
        }
        do {
            if let interval = settings.retention.duration {
                try sharedImportStore.cleanup(olderThan: Date().addingTimeInterval(-interval))
            }
        } catch {
            failures.append("分享附件：\(error.localizedDescription)")
        }
        do {
            try PastedImageExportStore(directory: pastedImageExportDirectory)
                .cleanup(olderThan: 24 * 3_600, preserving: clipboardProtectedExportFileNames())
        } catch {
            failures.append("临时导出：\(error.localizedDescription)")
        }
        if !failures.isEmpty {
            showNotice("维护清理部分失败：" + failures.joined(separator: "；"), duration: .seconds(4))
        }
    }
}
