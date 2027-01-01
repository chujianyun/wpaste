import AppKit
import Foundation

@MainActor
protocol PasteboardWriting: AnyObject {
    func write(_ payload: ClipboardPayload, asPlainText: Bool) -> Bool
}

@MainActor
final class InactivePasteboardWriter: PasteboardWriting {
    let isInactive = true

    func write(_ payload: ClipboardPayload, asPlainText: Bool) -> Bool { false }
}

@MainActor
final class SystemPasteboardWriter: PasteboardWriting {
    private let pasteboard: NSPasteboard
    private let applicationSupportDirectory: URL
    private let imageExportDirectory: URL

    init(
        pasteboard: NSPasteboard = .general,
        applicationSupportDirectory: URL? = nil,
        imageExportDirectory: URL? = nil
    ) {
        self.pasteboard = pasteboard
        self.applicationSupportDirectory = applicationSupportDirectory
            ?? ImageFileStore.defaultRootDirectory()
        self.imageExportDirectory = imageExportDirectory
            ?? PastedImageExportStore.defaultDirectory
    }

    func write(_ payload: ClipboardPayload, asPlainText: Bool) -> Bool {
        if asPlainText {
            let string = payload.plainTextRepresentation
            return writePrepared { pasteboard.setString(string, forType: .string) }
        }
        switch payload {
        case let .text(value):
            return writePrepared { pasteboard.setString(value, forType: .string) }
        case let .url(value):
            return writePrepared { pasteboard.writeObjects([value as NSURL]) }
        case let .image(metadata):
            let url = applicationSupportDirectory.appending(path: metadata.relativePath)
            guard let data = try? Data(contentsOf: url),
                  let bitmap = NSBitmapImageRep(data: data),
                  let png = bitmap.representation(using: .png, properties: [:]) else { return false }
            // A bitmap alone lets receiving apps invent the same name for every image.
            // Keep a named PNG outside history so deleting an entry cannot invalidate a pending paste.
            let filename = "WPaste-\(ContentFingerprint.make(forImageData: data)).png"
            let exportedURL = imageExportDirectory.appending(path: filename)
            do {
                try FileManager.default.createDirectory(at: imageExportDirectory, withIntermediateDirectories: true)
                try png.write(to: exportedURL, options: .atomic)
            } catch {
                return false
            }
            let item = NSPasteboardItem()
            item.setString(exportedURL.absoluteString, forType: .fileURL)
            item.setData(png, forType: .png)
            if let tiff = bitmap.tiffRepresentation { item.setData(tiff, forType: .tiff) }
            item.setString("", forType: .init(PasteboardSnapshot.restoredImageType))
            return writePrepared { pasteboard.writeObjects([item]) }
        case let .files(files):
            let urls = files.map { URL(fileURLWithPath: $0.path) as NSURL }
            guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path ?? "") }) else { return false }
            return writePrepared { pasteboard.writeObjects(urls) }
        }
    }

    /// Runs a pasteboard write and restores the previous contents if the
    /// system write unexpectedly fails. All fallible preparation must happen
    /// before this method is called so validation failures never clear the
    /// user's current clipboard.
    private func writePrepared(_ write: () -> Bool) -> Bool {
        let backup = backupPasteboard()
        pasteboard.clearContents()
        if write() { return true }
        restorePasteboard(backup)
        return false
    }

    private struct ItemBackup {
        let entries: [(type: NSPasteboard.PasteboardType, data: Data)]
    }

    private func backupPasteboard() -> [ItemBackup] {
        (pasteboard.pasteboardItems ?? []).map { item in
            ItemBackup(entries: item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            })
        }.filter { !$0.entries.isEmpty }
    }

    private func restorePasteboard(_ backup: [ItemBackup]) {
        pasteboard.clearContents()
        guard !backup.isEmpty else { return }
        let items: [NSPasteboardItem] = backup.map { backupItem in
            let item = NSPasteboardItem()
            for entry in backupItem.entries {
                item.setData(entry.data, forType: entry.type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }
}

enum PasteMode: Equatable, Sendable {
    case automatic(plainText: Bool)
    case copyOnly(plainText: Bool)

    var plainText: Bool {
        switch self {
        case let .automatic(value), let .copyOnly(value): value
        }
    }
}

enum PasteFallbackReason: Equatable, Sendable {
    case accessibilityPermissionMissing
    case targetUnavailable
    case activationFailed
    case keyEventFailed
}

enum PasteResult: Equatable, Sendable {
    case pasted
    case copiedOnly(PasteFallbackReason)
    case copied
    case unavailable
}

@MainActor
final class PasteCoordinator {
    private let pasteboard: PasteboardWriting
    private let accessibility: AccessibilityControlling
    private let closeOverlay: () -> Void
    private let suppressWrite: (Set<String>, Date) -> Void
    private var hasRequestedAccessibilityPermission = false

    init(
        pasteboard: PasteboardWriting,
        accessibility: AccessibilityControlling,
        closeOverlay: @escaping () -> Void,
        suppressWrite: @escaping (Set<String>, Date) -> Void = { _, _ in }
    ) {
        self.pasteboard = pasteboard
        self.accessibility = accessibility
        self.closeOverlay = closeOverlay
        self.suppressWrite = suppressWrite
    }

    func paste(item: ClipboardItem, mode: PasteMode, target: ApplicationTargeting?) -> PasteResult {
        var fingerprints: Set<String> = [item.fingerprint]
        if mode.plainText {
            // Plain-text writes produce a parsed .text payload whose fingerprint
            // differs from URL/image/file fingerprints. Suppress that exact
            // written representation as well so self-writes never create a
            // duplicate text history entry.
            fingerprints.insert(ContentFingerprint.make(for: .text(item.payload.plainTextRepresentation)))
        }
        guard pasteboard.write(item.payload, asPlainText: mode.plainText) else { return .unavailable }
        suppressWrite(fingerprints, .now.addingTimeInterval(2))
        closeOverlay()
        guard case .automatic = mode else { return .copied }
        guard accessibility.isTrusted else {
            if !hasRequestedAccessibilityPermission {
                hasRequestedAccessibilityPermission = true
                accessibility.requestPermission()
            }
            return .copiedOnly(.accessibilityPermissionMissing)
        }
        guard let target, target.isRunning else { return .copiedOnly(.targetUnavailable) }
        guard target.activateAndWait(timeout: 0.8) else { return .copiedOnly(.activationFailed) }
        guard accessibility.sendPasteCommand() else { return .copiedOnly(.keyEventFailed) }
        return .pasted
    }
}

extension ClipboardPayload {
    var plainTextRepresentation: String {
        switch self {
        case let .text(value): value
        case let .url(value): value.absoluteString
        case let .image(metadata): "图片 \(metadata.width) × \(metadata.height)"
        case let .files(files): files.map(\.path).joined(separator: "\n")
        }
    }
}
