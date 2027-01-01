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

    @Test func maintenanceCleansExpiredSharedImportsAndOldExports() async throws {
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
        try await Task.sleep(for: .milliseconds(120))

        #expect(!FileManager.default.fileExists(atPath: oldBatch.path))
        #expect(FileManager.default.fileExists(atPath: newBatch.path))
        #expect(!FileManager.default.fileExists(atPath: oldExport.path))
        #expect(FileManager.default.fileExists(atPath: newExport.path))
    }

    @Test func startupMaintenancePermissionFailureIsSurfacedWithoutCrash() async throws {
        let root = TestIsolation.makeTempDirectory()
        let sharedDirectory = root.appending(path: "SharedImports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sharedDirectory, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: sharedDirectory.appending(path: "old.txt"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: sharedDirectory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sharedDirectory.path)
            try? FileManager.default.removeItem(at: root)
        }
        let repository = try HistoryRepository.inMemory(imageFileStore: ImageFileStore(rootDirectory: root))
        let model = try TestIsolation.makeAppModel(
            settings: .default,
            repository: repository,
            root: root,
            sharedImportStore: SharedImportStore(directories: [sharedDirectory]),
            pastedImageExportDirectory: root.appending(path: "PastedImages", directoryHint: .isDirectory),
            runsMaintenance: true,
            startupDelay: .milliseconds(10)
        )
        defer { model.stop() }

        try await Task.sleep(for: .milliseconds(220))

        #expect(model.userNotice?.contains("维护清理部分失败") == true)
        #expect(model.userNotice?.contains("分享附件") == true)
    }

    @Test func clearHistoryImageDeletionFailureStillCleansOtherTargetsAndOrphanRecovery() throws {
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageFileStore(rootDirectory: root)
        let repository = try HistoryRepository.inMemory(imageFileStore: store)
        let imageData = Data([0x89, 0x50, 0x4E, 0x47])
        let item = try repository.upsert(
            candidate: ParsedClipboard(
                payload: .image(.init(width: 2, height: 2, relativePath: "")),
                source: source,
                imageData: imageData
            ),
            fingerprint: "image-fail-clean"
        )
        guard case let .image(metadata) = item.payload else {
            Issue.record("Expected image payload")
            return
        }
        let imageFile = root.appending(path: metadata.relativePath)
        #expect(FileManager.default.fileExists(atPath: imageFile.path))
        let imagesDirectory = root.appending(path: "Images", directoryHint: .isDirectory)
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
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: imagesDirectory.path)
            model.stop()
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: imagesDirectory.path)
        model.clearHistory()

        #expect(try repository.items().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: sharedDirectory.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: exportDirectory.path).isEmpty)
        #expect(model.userNotice?.contains("清空历史部分失败") == true)
        #expect(FileManager.default.fileExists(atPath: imageFile.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: imagesDirectory.path)
        try repository.removeOrphanImages()
        #expect(!FileManager.default.fileExists(atPath: imageFile.path))
    }

    @Test func overlayToastWrapsLongMessageWithoutTruncation() throws {
        let controller = OverlayWindowController()
        defer { controller.hideToast() }
        let longMessage = String(
            repeating: "无法打开历史数据库：SwiftData 存储初始化失败，请检查磁盘权限与数据库文件完整性；详细原因：The file couldn’t be opened because you don’t have permission to view it，路径位于本机 Application Support 目录。",
            count: 3
        )
        controller.showToast(longMessage, duration: .seconds(30))

        let window = try #require(controller.toastWindowForTesting)
        #expect(window.frame.height > 60)
        #expect(window.frame.width <= 760)
        let label = try #require(window.contentView?.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(label.stringValue == longMessage)
        #expect(label.maximumNumberOfLines == 0)
        #expect(label.lineBreakMode == .byWordWrapping)
        #expect(window.frame.height > 60)
        let layout = OverlayWindowController.toastLayout(for: longMessage, maxWidth: 760)
        #expect(layout.size.height > 60)

        let mediumMessage = "维护清理部分失败：分享附件：1 项清理失败（The file “SharedImports” couldn’t be opened because you don’t have permission to view it.）"
        controller.showToast(mediumMessage, duration: .seconds(30))
        let mediumWindow = try #require(controller.toastWindowForTesting)
        let mediumLabel = try #require(mediumWindow.contentView?.subviews.compactMap { $0 as? NSTextField }.first)
        let fitting = mediumLabel.sizeThatFits(NSSize(width: mediumLabel.frame.width, height: CGFloat.greatestFiniteMagnitude))
        let contentBounds = try #require(mediumWindow.contentView?.bounds)
        #expect(fitting.height <= mediumLabel.frame.height + 1)
        #expect(abs(mediumLabel.frame.width - (contentBounds.width - 44)) < 1)
        #expect(abs(mediumLabel.frame.height - (contentBounds.height - 24)) < 1)
        #expect(mediumLabel.stringValue == mediumMessage)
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

    @Test func canceledStartupDoesNotRunFinishStartupEarlyOrTwice() async throws {
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let sharedDirectory = root.appending(path: "SharedImports", directoryHint: .isDirectory)
        let oldBatch = sharedDirectory.appending(path: "old", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: oldBatch, withIntermediateDirectories: true)
        try Data("chat".utf8).write(to: oldBatch.appending(path: "chat.txt"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
            ofItemAtPath: oldBatch.path
        )
        var settings = AppSettings.default
        settings.retention = .oneDay
        let repository = try HistoryRepository.inMemory(imageFileStore: ImageFileStore(rootDirectory: root))
        let model = try TestIsolation.makeAppModel(
            settings: settings,
            repository: repository,
            root: root,
            sharedImportStore: SharedImportStore(directories: [sharedDirectory]),
            pastedImageExportDirectory: root.appending(path: "PastedImages", directoryHint: .isDirectory),
            runsMaintenance: true,
            startupDelay: .milliseconds(500)
        )
        defer { model.stop() }

        try await Task.sleep(for: .milliseconds(40))
        model.stop()
        model.start()
        try await Task.sleep(for: .milliseconds(140))

        // The canceled generation must not fall through into finishStartup.
        #expect(FileManager.default.fileExists(atPath: oldBatch.path))

        try await Task.sleep(for: .milliseconds(520))
        // The new generation runs maintenance once after its delay.
        #expect(!FileManager.default.fileExists(atPath: oldBatch.path))
    }

    @Test func canceledMaintenanceTaskDoesNotRunCleanupAfterStop() async throws {
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let sharedDirectory = root.appending(path: "SharedImports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sharedDirectory, withIntermediateDirectories: true)
        var settings = AppSettings.default
        settings.retention = .oneDay
        let model = try TestIsolation.makeAppModel(
            settings: settings,
            repository: try HistoryRepository.inMemory(imageFileStore: ImageFileStore(rootDirectory: root)),
            root: root,
            sharedImportStore: SharedImportStore(directories: [sharedDirectory]),
            runsMaintenance: true,
            startupDelay: .zero
        )
        defer { model.stop() }
        try await Task.sleep(for: .milliseconds(120))

        let batch = sharedDirectory.appending(path: "post-ready", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try Data("chat".utf8).write(to: batch.appending(path: "chat.txt"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
            ofItemAtPath: batch.path
        )
        try await Task.sleep(for: .milliseconds(80))
        #expect(FileManager.default.fileExists(atPath: batch.path))

        model.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(FileManager.default.fileExists(atPath: batch.path))
    }

    @Test func clearHistoryPreservesInjectedProtectedExports() throws {
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let exportDirectory = root.appending(path: "PastedImages", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let keep = exportDirectory.appending(path: "keep.png")
        let extra = exportDirectory.appending(path: "extra.png")
        try Data("keep".utf8).write(to: keep)
        try Data("extra".utf8).write(to: extra)
        let repository = try HistoryRepository.inMemory()
        let model = try TestIsolation.makeAppModel(
            repository: repository,
            root: root,
            pastedImageExportDirectory: exportDirectory,
            exportProtectionReader: ProtectedExportFileNamesReader { _ in ["keep.png"] }
        )
        defer { model.stop() }

        model.clearHistory()

        #expect(FileManager.default.fileExists(atPath: keep.path))
        #expect(!FileManager.default.fileExists(atPath: extra.path))
    }

    @Test func overlayToastShortCopyMessageFitsOnSingleLine() throws {
        let controller = OverlayWindowController()
        defer { controller.hideToast() }
        let short = "已复制到剪贴板"
        controller.showToast(short, duration: .seconds(30))

        let window = try #require(controller.toastWindowForTesting)
        let label = try #require(window.contentView?.subviews.compactMap { $0 as? NSTextField }.first)
        let fitting = label.sizeThatFits(NSSize(width: label.frame.width, height: CGFloat.greatestFiniteMagnitude))
        #expect(label.stringValue == short)
        #expect(fitting.width <= label.frame.width + 1)
        #expect(fitting.height <= label.frame.height + 1)
        #expect(fitting.height <= 17)
        #expect(window.frame.height >= 40 && window.frame.height <= 46)
    }

    @Test func overlayToastWithExplicitNewlinesDoesNotClip() throws {
        let controller = OverlayWindowController()
        defer { controller.hideToast() }
        let message = "第一行\n第二行\n第三行\n第四行\n第五行"
        controller.showToast(message, duration: .seconds(30))

        let window = try #require(controller.toastWindowForTesting)
        let label = try #require(window.contentView?.subviews.compactMap { $0 as? NSTextField }.first)
        let fitting = label.sizeThatFits(NSSize(width: label.frame.width, height: CGFloat.greatestFiniteMagnitude))
        #expect(label.stringValue == message)
        #expect(fitting.height > 60)
        #expect(fitting.height <= label.frame.height + 1)
        #expect(window.frame.height >= 100)
    }

    @Test func historyStoreReloadsAfterImageDeletionFailure() throws {
        let root = TestIsolation.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageFileStore(rootDirectory: root)
        let repository = try HistoryRepository.inMemory(imageFileStore: store)
        let item = try repository.upsert(
            candidate: ParsedClipboard(
                payload: .image(.init(width: 2, height: 2, relativePath: "")),
                source: source,
                imageData: Data([1, 2, 3, 4])
            ),
            fingerprint: "delete-reload"
        )
        let history = HistoryStore(repository: repository)
        try history.reload()
        #expect(history.items.count == 1)
        let imagesDirectory = root.appending(path: "Images", directoryHint: .isDirectory)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: imagesDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: imagesDirectory.path) }

        #expect(throws: CleanupError.self) {
            try history.delete(id: item.id)
        }
        #expect(history.items.isEmpty)
        #expect(try repository.items().isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: imagesDirectory.path)
        try repository.removeOrphanImages()
    }
}
