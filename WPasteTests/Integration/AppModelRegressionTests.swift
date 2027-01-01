import AppKit
import Foundation
import SwiftUI
import Testing
@testable import WPaste

@MainActor
struct AppModelRegressionTests {
    private let source = ClipboardSource(bundleIdentifier: "com.apple.Safari", name: "Safari")

    @Test func menuBarPausePersistsImmediatelyWithoutSettingsWindow() throws {
        let preferences = InMemoryPreferences()
        let persistence = SettingsPersistence(defaults: preferences)
        let model = try TestIsolation.makeAppModel(settings: .default, settingsPersistence: persistence)
        defer { model.stop() }

        model.setRecordingPaused(true)

        #expect(SettingsPersistence(defaults: preferences).load().recordingPaused)
        #expect(model.settings.recordingPaused)

        model.setRecordingPaused(false)
        #expect(!SettingsPersistence(defaults: preferences).load().recordingPaused)
    }

    @Test func loginItemSyncsWhenSettingsPersist() throws {
        let loginItem = TestLoginItem()
        let model = try TestIsolation.makeAppModel(loginItem: loginItem)
        defer { model.stop() }

        model.settings.launchAtLogin = true
        model.persistSettings()

        #expect(loginItem.setEnabledCalls == [true])
        #expect(loginItem.isEnabled)
    }

    @Test func loginItemFailureShowsNotice() throws {
        final class FailingLoginItem: LoginItemControlling {
            var isEnabled: Bool { false }
            func setEnabled(_ enabled: Bool) throws { throw NSError(domain: "test", code: 1) }
        }
        let model = try TestIsolation.makeAppModel(loginItem: FailingLoginItem())
        defer { model.stop() }

        model.settings.launchAtLogin = true
        model.persistSettings()

        #expect(model.userNotice?.contains("设置保存失败") == true)
    }

    @Test func terminateLifecycleClearsHistorySharedImportsAndExports() throws {
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try HistoryRepository.inMemory(imageFileStore: ImageFileStore(rootDirectory: root))
        _ = try repository.upsert(payload: .text("private"), fingerprint: "private", source: source)
        let sharedDirectory = root.appending(path: "SharedImports", directoryHint: .isDirectory)
        let importBatch = sharedDirectory.appending(path: "batch", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: importBatch, withIntermediateDirectories: true)
        try Data("chat".utf8).write(to: importBatch.appending(path: "chat.txt"))
        let exportDirectory = root.appending(path: "PastedImages", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        try Data("png".utf8).write(to: exportDirectory.appending(path: "export.png"))
        var settings = AppSettings.default
        settings.clearHistoryOnQuit = true
        let model = try TestIsolation.makeAppModel(
            settings: settings,
            repository: repository,
            root: root,
            sharedImportStore: SharedImportStore(directories: [sharedDirectory]),
            pastedImageExportDirectory: exportDirectory
        )

        model.handleWillTerminate()

        #expect(try repository.items().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: sharedDirectory.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: exportDirectory.path).isEmpty)
        // Idempotent second stop must not throw or double-clean.
        model.handleWillTerminate()
    }

    @Test func maintenanceCleansExpiredSharedImportsAndOldExports() throws {
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let sharedDirectory = root.appending(path: "SharedImports", directoryHint: .isDirectory)
        let oldBatch = sharedDirectory.appending(path: "old", directoryHint: .isDirectory)
        let newBatch = sharedDirectory.appending(path: "new", directoryHint: .isDirectory)
        for batch in [oldBatch, newBatch] {
            try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
            try Data("chat".utf8).write(to: batch.appending(path: "chat.txt"))
        }
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
            ofItemAtPath: oldBatch.path
        )
        let exportDirectory = root.appending(path: "PastedImages", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let oldExport = exportDirectory.appending(path: "old.png")
        let newExport = exportDirectory.appending(path: "new.png")
        try Data("old".utf8).write(to: oldExport)
        try Data("new".utf8).write(to: newExport)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
            ofItemAtPath: oldExport.path
        )
        var settings = AppSettings.default
        settings.retention = .oneDay
        let repository = try HistoryRepository.inMemory(imageFileStore: ImageFileStore(rootDirectory: root))
        let model = try TestIsolation.makeAppModel(
            settings: settings,
            repository: repository,
            root: root,
            sharedImportStore: SharedImportStore(directories: [sharedDirectory]),
            pastedImageExportDirectory: exportDirectory,
            runsMaintenance: true
        )
        defer { model.stop() }

        #expect(!FileManager.default.fileExists(atPath: oldBatch.path))
        #expect(FileManager.default.fileExists(atPath: newBatch.path))
        #expect(!FileManager.default.fileExists(atPath: oldExport.path))
        #expect(FileManager.default.fileExists(atPath: newExport.path))
    }

    @Test func clearHistoryAlsoCleansSharedImportsAndExports() throws {
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try HistoryRepository.inMemory(imageFileStore: ImageFileStore(rootDirectory: root))
        _ = try repository.upsert(payload: .text("item"), fingerprint: "item", source: source)
        let sharedDirectory = root.appending(path: "SharedImports", directoryHint: .isDirectory)
        let batch = sharedDirectory.appending(path: "batch", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try Data("chat".utf8).write(to: batch.appending(path: "chat.txt"))
        let exportDirectory = root.appending(path: "PastedImages", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        try Data("png".utf8).write(to: exportDirectory.appending(path: "export.png"))
        let model = try TestIsolation.makeAppModel(
            repository: repository,
            root: root,
            sharedImportStore: SharedImportStore(directories: [sharedDirectory]),
            pastedImageExportDirectory: exportDirectory
        )
        defer { model.stop() }

        model.clearHistory()

        #expect(try repository.items().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: sharedDirectory.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: exportDirectory.path).isEmpty)
    }

    @Test func copyOnlyUpdatesLastUsedAtWithoutActivatingOrSendingPaste() throws {
        let repository = try HistoryRepository.inMemory()
        let oldDate = Date(timeIntervalSince1970: 1_000)
        let item = try repository.upsert(payload: .text("copy me"), fingerprint: "copy", source: source, at: oldDate)
        let writer = SpyPasteboardWriter()
        let accessibility = SpyAccessibility()
        let model = try TestIsolation.makeAppModel(
            repository: repository,
            pasteboardWriter: writer,
            accessibility: accessibility
        )
        defer { model.stop() }

        model.copy(item)

        #expect(writer.writes.count == 1)
        #expect(writer.writes.first?.payload == item.payload)
        #expect(writer.writes.first?.asPlainText == false)
        #expect(accessibility.sendCount == 0)
        #expect(model.userNotice == "已复制到剪贴板")
        let updated = try repository.items().first
        #expect(updated?.id == item.id)
        #expect(updated?.lastUsedAt ?? oldDate > oldDate)
    }

    @Test func automaticPasteAccessibilityFallbackNotifiesAndTouchesItem() throws {
        let repository = try HistoryRepository.inMemory()
        let oldDate = Date(timeIntervalSince1970: 1_000)
        let item = try repository.upsert(payload: .text("paste me"), fingerprint: "paste", source: source, at: oldDate)
        let writer = SpyPasteboardWriter()
        let accessibility = SpyAccessibility()
        accessibility.isTrusted = false
        let model = try TestIsolation.makeAppModel(
            repository: repository,
            pasteboardWriter: writer,
            accessibility: accessibility
        )
        defer { model.stop() }

        model.paste(item, plainText: false)
        model.paste(item, plainText: false)

        #expect(model.userNotice?.contains("需要辅助功能权限") == true)
        #expect(accessibility.requestCount == 1)
        #expect(accessibility.sendCount == 0)
        let updated = try repository.items().first
        #expect(updated?.lastUsedAt ?? oldDate > oldDate)
    }

    @Test func unavailablePasteDoesNotTouchItemAndShowsReason() throws {
        let repository = try HistoryRepository.inMemory()
        let oldDate = Date(timeIntervalSince1970: 1_000)
        let item = try repository.upsert(payload: .text("write fails"), fingerprint: "fail", source: source, at: oldDate)
        let writer = SpyPasteboardWriter()
        writer.result = false
        let accessibility = SpyAccessibility()
        let model = try TestIsolation.makeAppModel(
            repository: repository,
            pasteboardWriter: writer,
            accessibility: accessibility
        )
        defer { model.stop() }

        model.paste(item, plainText: false)

        #expect(model.userNotice == "内容不可用，未更改剪贴板")
        #expect(try repository.items().first?.lastUsedAt == oldDate)
    }

    @Test func clearPreviewCacheClearsInjectedSharedService() async throws {
        let url = URL(string: "https://example.com/page")!
        var fetchCount = 0
        let service = LinkPreviewService { requestedURL in
            fetchCount += 1
            return LinkPreview(title: "Title", originalURL: requestedURL)
        }
        _ = await service.preview(for: url, enabled: true)
        #expect(service.cachedPreviewCount == 1)
        let model = try TestIsolation.makeAppModel(linkPreviewService: service)
        defer { model.stop() }

        model.clearPreviewCache()

        #expect(service.cachedPreviewCount == 0)
        #expect(model.userNotice == "预览缓存已清理")
        _ = await service.preview(for: url, enabled: true)
        #expect(fetchCount == 2)
    }

    @Test func shortcutUpdatesPersistAndFormatForMenuBar() throws {
        let manager = TestIsolation.makeShortcutManager()
        let preferences = InMemoryPreferences()
        let persistence = ShortcutPersistence(defaults: preferences)
        let model = try TestIsolation.makeAppModel(shortcutManager: manager, shortcutPersistence: persistence)
        defer { model.stop() }

        model.updateShortcut(.quickPaste, to: Shortcut(keyCode: 0, modifiers: [.command]))
        #expect(model.userNotice?.contains("1–9") == true)
        #expect(model.shortcut(for: .quickPaste) == ShortcutManager.defaultShortcuts[.quickPaste])

        let optionTwo = Shortcut(keyCode: 19, modifiers: [.option])
        model.updateShortcut(.quickPaste, to: optionTwo)
        #expect(model.userNotice == nil)
        #expect(model.shortcut(for: .quickPaste) == optionTwo)
        #expect(ShortcutPersistence(defaults: preferences).load()[.quickPaste] == optionTwo)
        #expect(model.shortcutDescription(.quickPaste) == "⌥1…9")

        let optionCommandC = Shortcut(keyCode: 8, modifiers: [.command, .option])
        model.updateShortcut(.showHistory, to: optionCommandC)
        #expect(model.shortcut(for: .showHistory) == optionCommandC)
        #expect(model.shortcutDescription(.showHistory) == "⌥⌘C")
        #expect(model.shortcut(for: .showHistory)?.keyEquivalent == KeyEquivalent("c"))
        #expect(model.shortcut(for: .showHistory)?.eventModifiers.contains(.option) == true)
        #expect(model.shortcut(for: .showHistory)?.eventModifiers.contains(.command) == true)

        model.resetShortcuts()
        #expect(model.shortcut(for: .showHistory) == ShortcutManager.defaultShortcuts[.showHistory])
        #expect(ShortcutPersistence(defaults: preferences).load()[.showHistory] == ShortcutManager.defaultShortcuts[.showHistory])
    }

    @Test func repositoryLoadFailureIsSurfaced() throws {
        struct SimulatedDatabaseError: LocalizedError {
            var errorDescription: String? { "模拟数据库损坏" }
        }
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(
            settings: .default,
            shortcutManager: TestIsolation.makeShortcutManager(),
            repository: nil,
            repositoryProvider: { throw SimulatedDatabaseError() },
            settingsPersistence: TestIsolation.makePersistence(),
            shortcutPersistence: TestIsolation.makeShortcutPersistence(),
            onboardingStateStore: TestIsolation.makeOnboardingStore(),
            loginItem: TestLoginItem(),
            linkPreviewService: LinkPreviewService { _ in nil },
            sharedImportStore: SharedImportStore(directories: [root.appending(path: "SharedImports")]),
            pastedImageExportDirectory: root.appending(path: "PastedImages"),
            startsMonitoring: false,
            runsMaintenance: false,
            presentsOnboarding: false,
            observesTermination: false
        )
        defer { model.stop() }

        #expect(model.repository == nil)
        #expect(model.userNotice?.contains("无法打开历史数据库") == true)
        #expect(model.userNotice?.contains("模拟数据库损坏") == true)

        model.showHistory()
        #expect(model.userNotice?.contains("无法打开历史数据库") == true)
    }

    @Test func overlayToastIsVisibleAndAutoDismisses() async throws {
        let controller = OverlayWindowController()
        controller.showToast("测试提示", duration: .milliseconds(100))
        #expect(controller.hasVisibleToast)
        try await Task.sleep(for: .milliseconds(350))
        #expect(!controller.hasVisibleToast)
    }
}
