import Foundation
import Testing
@testable import WPaste

struct SharedChatArchiveTests {
    @Test func extractsDeflatedWeChatZipAndFormatsTranscriptWithAttachmentPaths() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-share-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let sourceDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        let imagesDir = sourceDir.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)

        let transcript = "\u{FEFF}张三 10:01\r\n方案已经确认好了\r\n\r\n李四 10:02\r\n收到，请看附件\r\n"
        try transcript.write(
            to: sourceDir.appendingPathComponent("聊天记录.txt"),
            atomically: true,
            encoding: .utf8
        )
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(
            to: imagesDir.appendingPathComponent("截屏.png")
        )
        try Data("PDF".utf8).write(
            to: sourceDir.appendingPathComponent("需求说明.pdf")
        )

        let zipURL = tempRoot.appendingPathComponent("wechat-export.zip")
        try createZip(from: sourceDir, to: zipURL)

        let destinationDir = tempRoot.appendingPathComponent("imports", isDirectory: true)
        let formatter = SharedChatArchiveFormatter()
        let result = try formatter.importArchive(at: zipURL, destinationRoot: destinationDir)

        #expect(result.clipboardText.contains("张三 10:01\n方案已经确认好了"))
        #expect(result.clipboardText.contains("李四 10:02\n收到，请看附件"))
        #expect(!result.clipboardText.contains("\u{FEFF}"))
        #expect(!result.clipboardText.contains("\r"))
        #expect(result.attachmentURLs.count == 2)
        for attachmentURL in result.attachmentURLs {
            #expect(FileManager.default.fileExists(atPath: attachmentURL.path))
            #expect(result.clipboardText.contains(attachmentURL.path))
        }
        #expect(result.summary.contains("2 个附件"))
    }

    @Test func extractsTextOnlyZipWithoutAttachmentFooter() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-share-textonly-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let sourceDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try "小明: 明天下午三点开会\n小红: 好的".write(
            to: sourceDir.appendingPathComponent("chat.txt"),
            atomically: true,
            encoding: .utf8
        )

        let zipURL = tempRoot.appendingPathComponent("text-only.zip")
        try createZip(from: sourceDir, to: zipURL)

        let destinationDir = tempRoot.appendingPathComponent("imports", isDirectory: true)
        let result = try SharedChatArchiveFormatter().importArchive(at: zipURL, destinationRoot: destinationDir)

        #expect(result.clipboardText == "小明: 明天下午三点开会\n小红: 好的")
        #expect(result.attachmentURLs.isEmpty)
        #expect(!result.clipboardText.contains("附件"))
    }

    @Test func rejectsZipSlipPathTraversalEntries() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zipslip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let maliciousZip = tempRoot.appendingPathComponent("malicious.zip")
        try writeStoredZip(
            entries: [
                ("../escape.txt", Data("bad".utf8)),
                ("safe/chat.txt", Data("安全消息".utf8))
            ],
            to: maliciousZip
        )

        let extractDir = tempRoot.appendingPathComponent("out", isDirectory: true)
        let extracted = try ZipArchiveExtractor.extract(archiveURL: maliciousZip, to: extractDir)

        #expect(extracted.count == 1)
        #expect(extracted[0].lastPathComponent == "chat.txt")
        #expect(!FileManager.default.fileExists(atPath: tempRoot.appendingPathComponent("escape.txt").path))
    }

    @Test func formatsAttachmentsOnlyArchiveWithPaths() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-share-media-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let sourceDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try Data([0xFF, 0xD8, 0xFF]).write(to: sourceDir.appendingPathComponent("photo.jpg"))

        let zipURL = tempRoot.appendingPathComponent("media.zip")
        try createZip(from: sourceDir, to: zipURL)

        let destinationDir = tempRoot.appendingPathComponent("imports", isDirectory: true)
        let result = try SharedChatArchiveFormatter().importArchive(at: zipURL, destinationRoot: destinationDir)

        #expect(result.attachmentURLs.count == 1)
        #expect(result.clipboardText.contains(result.attachmentURLs[0].path))
    }

    @Test func formatsPlainTextInputDirectly() {
        let result = SharedChatArchiveFormatter().formatPlainText("  hello\r\nworld  \n")
        #expect(result.clipboardText == "hello\nworld")
        #expect(result.attachmentURLs.isEmpty)
    }

    @Test func embedsShareExtensionAcceptingZipArchives() throws {
        let extensionURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/PlugIns/WPasteShareExtension.appex", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: extensionURL.path))

        let plistURL = extensionURL.appendingPathComponent("Contents/Info.plist")
        let plistData = try Data(contentsOf: plistURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        )
        let nsExtension = try #require(plist["NSExtension"] as? [String: Any])
        #expect(nsExtension["NSExtensionPointIdentifier"] as? String == "com.apple.share-services")
        let attributes = try #require(nsExtension["NSExtensionAttributes"] as? [String: Any])
        let rule = try #require(attributes["NSExtensionActivationRule"] as? String)
        #expect(rule.contains("public.zip-archive"))
    }

    private func createZip(from directory: URL, to zipURL: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = directory
        process.arguments = ["-rq", zipURL.path, "."]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    private func writeStoredZip(entries: [(String, Data)], to url: URL) throws {
        var archive = Data()
        var centralDirectory = Data()
        var offsets: [UInt32] = []

        for (name, content) in entries {
            let nameData = Data(name.utf8)
            offsets.append(UInt32(archive.count))
            // Local file header
            archive.appendLE(UInt32(0x04034b50))
            archive.appendLE(UInt16(20)) // version
            archive.appendLE(UInt16(0x0800)) // UTF-8 flag
            archive.appendLE(UInt16(0)) // store
            archive.appendLE(UInt16(0)) // mod time
            archive.appendLE(UInt16(0)) // mod date
            archive.appendLE(UInt32(0)) // crc32 (unchecked in store test)
            archive.appendLE(UInt32(content.count))
            archive.appendLE(UInt32(content.count))
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0)) // extra len
            archive.append(nameData)
            archive.append(content)
        }

        let cdOffset = UInt32(archive.count)
        for (index, (name, content)) in entries.enumerated() {
            let nameData = Data(name.utf8)
            centralDirectory.appendLE(UInt32(0x02014b50))
            centralDirectory.appendLE(UInt16(20))
            centralDirectory.appendLE(UInt16(20))
            centralDirectory.appendLE(UInt16(0x0800))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt32(0))
            centralDirectory.appendLE(UInt32(content.count))
            centralDirectory.appendLE(UInt32(content.count))
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt32(0))
            centralDirectory.appendLE(offsets[index])
            centralDirectory.append(nameData)
        }

        archive.append(centralDirectory)
        // End of central directory
        archive.appendLE(UInt32(0x06054b50))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt32(centralDirectory.count))
        archive.appendLE(cdOffset)
        archive.appendLE(UInt16(0))

        try archive.write(to: url)
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
