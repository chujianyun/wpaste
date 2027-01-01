import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ShareViewController: NSViewController {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "正在提取内容…")
    private let detailLabel = NSTextField(wrappingLabelWithString: "准备写入剪贴板，供其他 AI 应用直接粘贴")
    private let closeButton = NSButton(title: "完成", target: nil, action: nil)
    private var autoDismissTask: Task<Void, Never>?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        container.wantsLayer = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "WPaste")
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        iconView.contentTintColor = .controlAccentColor

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail

        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 2

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.bezelStyle = .rounded
        closeButton.controlSize = .small
        closeButton.target = self
        closeButton.action = #selector(closeExtension)
        closeButton.isHidden = true

        container.addSubview(iconView)
        container.addSubview(titleLabel)
        container.addSubview(detailLabel)
        container.addSubview(closeButton)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            iconView.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            iconView.widthAnchor.constraint(equalToConstant: 26),
            iconView.heightAnchor.constraint(equalToConstant: 26),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),

            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),

            closeButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            closeButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14)
        ])

        self.view = container
        self.preferredContentSize = NSSize(width: 320, height: 120)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        Task { [weak self] in
            await self?.processSharedItems()
        }
    }

    @objc private func closeExtension() {
        autoDismissTask?.cancel()
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }

    private func processSharedItems() async {
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem] else {
            showFailure("未收到可处理的内容")
            return
        }

        let providers = inputItems.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else {
            showFailure("未收到可处理的附件或文本")
            return
        }

        do {
            let result = try await extractResult(from: providers)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(result.clipboardText, forType: .string)

            showSuccess(result.summary)
            autoDismissTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                self?.closeExtension()
            }
        } catch {
            showFailure(error.localizedDescription)
        }
    }

    private func extractResult(from providers: [NSItemProvider]) async throws -> SharedImportResult {
        let formatter = SharedChatArchiveFormatter()
        let destinationRoot = try importRootDirectory()
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-share-staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        var fileURLs: [URL] = []
        var plainTexts: [String] = []

        var providerError: Error?
        for provider in providers {
            do {
                if let url = try await loadStagedFile(
                    from: provider,
                    preferredTypes: [
                        UTType.zip.identifier,
                        UTType.fileURL.identifier,
                        UTType.image.identifier
                    ],
                    stagingDirectory: stagingDir
                ) {
                    fileURLs.append(url)
                    continue
                }
            } catch {
                // A failed file attachment must not discard usable plain text
                // from the same share item.
                providerError = error
            }
            do {
                if let text = try await loadPlainText(from: provider) {
                    plainTexts.append(text)
                }
            } catch {
                providerError = providerError ?? error
            }
        }

        if !fileURLs.isEmpty {
            let fileResult = try formatter.importFileURLs(fileURLs, destinationRoot: destinationRoot)
            return formatter.merging(plainTexts: plainTexts, into: fileResult)
        }
        if !plainTexts.isEmpty {
            return formatter.formatPlainText(plainTexts.joined(separator: "\n\n"))
        }
        if let providerError { throw providerError }
        throw ZipArchiveError.emptyArchive
    }

    private func loadStagedFile(
        from provider: NSItemProvider,
        preferredTypes: [String],
        stagingDirectory: URL
    ) async throws -> URL? {
        for typeIdentifier in preferredTypes where provider.hasItemConformingToTypeIdentifier(typeIdentifier) {
            if let url = try await copyFileRepresentation(
                from: provider,
                typeIdentifier: typeIdentifier,
                stagingDirectory: stagingDirectory
            ) {
                return url
            }
        }
        return nil
    }

    private func copyFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        stagingDirectory: URL
    ) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let fileName = url.lastPathComponent.isEmpty ? "shared-item" : url.lastPathComponent
                let stagedURL = stagingDirectory
                    .appendingPathComponent("\(UUID().uuidString)-\(fileName)")
                do {
                    try FileManager.default.copyItem(at: url, to: stagedURL)
                    continuation.resume(returning: stagedURL)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func loadPlainText(from provider: NSItemProvider) async throws -> String? {
        let typeIdentifier = UTType.plainText.identifier
        guard provider.hasItemConformingToTypeIdentifier(typeIdentifier) else {
            return nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                if let string = item as? String {
                    continuation.resume(returning: string)
                    return
                }
                if let attributed = item as? NSAttributedString {
                    continuation.resume(returning: attributed.string)
                    return
                }
                if let data = item as? Data, let string = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: string)
                    return
                }
                continuation.resume(returning: nil)
            }
        }
    }

    private func importRootDirectory() throws -> URL {
        let directory = SharedImportLocations.currentImportsDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func showSuccess(_ summary: String) {
        iconView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "成功")
        iconView.contentTintColor = .systemGreen
        titleLabel.stringValue = "已复制到剪贴板"
        detailLabel.stringValue = "\(summary)，切到 AI 应用按 ⌘V 即可粘贴"
        closeButton.isHidden = false
    }

    private func showFailure(_ message: String) {
        iconView.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "失败")
        iconView.contentTintColor = .systemOrange
        titleLabel.stringValue = "提取失败"
        detailLabel.stringValue = message
        closeButton.title = "关闭"
        closeButton.isHidden = false
    }
}
