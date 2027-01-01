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

    @Test func mergingPlainTextAndFileArchivePreservesBoth() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-share-mixed-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let sourceDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try "聊天记录正文".write(to: sourceDir.appendingPathComponent("chat.txt"), atomically: true, encoding: .utf8)
        let zipURL = tempRoot.appendingPathComponent("mixed.zip")
        try createZip(from: sourceDir, to: zipURL)
        let destination = tempRoot.appendingPathComponent("imports", isDirectory: true)
        let formatter = SharedChatArchiveFormatter()
        let fileResult = try formatter.importArchive(at: zipURL, destinationRoot: destination)

        let merged = formatter.merging(plainTexts: ["补充的纯文本说明"], into: fileResult)

        #expect(merged.clipboardText.contains("补充的纯文本说明"))
        #expect(merged.clipboardText.contains("聊天记录正文"))
        #expect(merged.clipboardText.contains("---"))
        #expect(merged.attachmentURLs == fileResult.attachmentURLs)
        #expect(merged.summary.contains("聊天记录"))
    }

    @Test func mergingEmptyPlainTextLeavesFileResultUnchanged() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-share-mixed-empty-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let sourceDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try "只有文件".write(to: sourceDir.appendingPathComponent("chat.txt"), atomically: true, encoding: .utf8)
        let zipURL = tempRoot.appendingPathComponent("empty-note.zip")
        try createZip(from: sourceDir, to: zipURL)
        let formatter = SharedChatArchiveFormatter()
        let fileResult = try formatter.importArchive(at: zipURL, destinationRoot: tempRoot.appendingPathComponent("imports"))

        let merged = formatter.merging(plainTexts: ["  \n"], into: fileResult)

        #expect(merged == fileResult)
    }

    @Test func rejectsArchiveWithChecksumMismatch() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-crc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let zipURL = tempRoot.appendingPathComponent("bad-crc.zip")
        try writeStoredZip(
            entries: [("chat.txt", Data("hello".utf8))],
            to: zipURL,
            crcOverride: 0xDEAD_BEEF
        )

        #expect(throws: ZipArchiveError.checksumMismatch("chat.txt")) {
            _ = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: tempRoot.appendingPathComponent("out"))
        }
    }

    @Test func rejectsAbsurdDeclaredUncompressedSizeBeforeAllocating() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-size-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let zipURL = tempRoot.appendingPathComponent("bomb.zip")
        try writeStoredZip(
            entries: [("huge.bin", Data("x".utf8))],
            to: zipURL,
            declaredSizeOverride: UInt32.max
        )

        #expect(throws: ZipArchiveError.entryTooLarge("huge.bin")) {
            _ = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: tempRoot.appendingPathComponent("out"))
        }
    }

    @Test func rejectsArchiveExceedingTotalSizeLimit() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-total-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let zipURL = tempRoot.appendingPathComponent("too-big-total.zip")
        let content = Data(repeating: 7, count: 100)
        try writeStoredZip(
            entries: [("a.bin", content), ("b.bin", content)],
            to: zipURL
        )
        var limits = ZipArchiveExtractor.Limits.standard
        limits.maxEntryUncompressedSize = 128
        limits.maxTotalUncompressedSize = 150

        #expect(throws: ZipArchiveError.entryTooLarge("b.bin")) {
            _ = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: tempRoot.appendingPathComponent("out"), limits: limits)
        }
    }

    @Test func rejectsTooManyEntries() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-count-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let zipURL = tempRoot.appendingPathComponent("too-many.zip")
        try writeStoredZip(
            entries: [("a.txt", Data("a".utf8)), ("b.txt", Data("b".utf8)), ("c.txt", Data("c".utf8))],
            to: zipURL
        )
        var limits = ZipArchiveExtractor.Limits.standard
        limits.maxEntryCount = 2

        #expect(throws: ZipArchiveError.tooManyEntries) {
            _ = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: tempRoot.appendingPathComponent("out"), limits: limits)
        }
    }

    @Test func extractsEmptyDeflatedFile() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-empty-deflate-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let zipURL = tempRoot.appendingPathComponent("empty-deflate.zip")
        try writeRawZip(entries: [
            RawZipEntry(name: "empty.txt", storedData: Data([0x03, 0x00]), uncompressedData: Data(), method: 8)
        ], to: zipURL)

        let output = tempRoot.appendingPathComponent("out")
        let files = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: output)

        #expect(files.count == 1)
        #expect(files[0].lastPathComponent == "empty.txt")
        #expect(FileManager.default.fileExists(atPath: files[0].path))
        #expect(try Data(contentsOf: files[0]).isEmpty)
    }

    @Test func failedExtractionCleansPartialFilesAndStagingDirectory() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-partial-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let zipURL = tempRoot.appendingPathComponent("bad-second.zip")
        try writeRawZip(entries: [
            RawZipEntry(name: "first.txt", storedData: Data("ok".utf8), uncompressedData: Data("ok".utf8), method: 0),
            RawZipEntry(name: "second.txt", storedData: Data("bad".utf8), uncompressedData: Data("bad".utf8), method: 0, crcOverride: 0xDEAD_BEEF)
        ], to: zipURL)

        let output = tempRoot.appendingPathComponent("out")
        #expect(throws: ZipArchiveError.checksumMismatch("second.txt")) {
            _ = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        #expect(!leftovers.contains(where: { $0.hasPrefix(".wpaste-zip-stage-") }))
    }

    @Test func failedExtractionKeepsExistingDestinationUntouched() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-existing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let output = tempRoot.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let existing = output.appendingPathComponent("existing.txt")
        try Data("keep".utf8).write(to: existing)
        let zipURL = tempRoot.appendingPathComponent("bad-second.zip")
        try writeRawZip(entries: [
            RawZipEntry(name: "first.txt", storedData: Data("ok".utf8), uncompressedData: Data("ok".utf8), method: 0),
            RawZipEntry(name: "second.txt", storedData: Data("bad".utf8), uncompressedData: Data("bad".utf8), method: 0, crcOverride: 0xDEAD_BEEF)
        ], to: zipURL)

        #expect(throws: ZipArchiveError.checksumMismatch("second.txt")) {
            _ = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: output)
        }
        #expect(FileManager.default.fileExists(atPath: existing.path))
        #expect(!FileManager.default.fileExists(atPath: output.appendingPathComponent("first.txt").path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        #expect(!leftovers.contains(where: { $0.hasPrefix(".wpaste-zip-stage-") }))
    }

    @Test func failedFormatterImportCleansBatchDirectory() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-formatter-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let importsRoot = tempRoot.appendingPathComponent("imports", isDirectory: true)
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)
        let zipURL = tempRoot.appendingPathComponent("bad-second.zip")
        try writeRawZip(entries: [
            RawZipEntry(name: "first.txt", storedData: Data("ok".utf8), uncompressedData: Data("ok".utf8), method: 0),
            RawZipEntry(name: "second.txt", storedData: Data("bad".utf8), uncompressedData: Data("bad".utf8), method: 0, crcOverride: 0xDEAD_BEEF)
        ], to: zipURL)

        #expect(throws: ZipArchiveError.checksumMismatch("second.txt")) {
            _ = try SharedChatArchiveFormatter().importArchive(at: zipURL, destinationRoot: importsRoot)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path).isEmpty)
    }

    @Test func fuzzMalformedArchivesNeverCrashOrLeaveStagingDirectories() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-fuzz-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let validData = buildRawZip(entries: [
            RawZipEntry(name: "chat.txt", storedData: Data("hello".utf8), uncompressedData: Data("hello".utf8), method: 0)
        ])
        var cases: [Data] = [Data(), Data([0x50, 0x4B, 0x05, 0x06]), validData]
        for length in stride(from: 0, to: validData.count, by: max(1, validData.count / 12)) {
            cases.append(validData.prefix(length))
        }
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for _ in 0..<80 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let length = Int(state % 220)
            var bytes = [UInt8]()
            bytes.reserveCapacity(length)
            for _ in 0..<length {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                bytes.append(UInt8(truncatingIfNeeded: state >> 24))
            }
            cases.append(Data(bytes))
        }
        for (index, data) in cases.enumerated() {
            let output = tempRoot.appendingPathComponent("case-\(index)")
            _ = try? ZipArchiveExtractor.extract(data: data, to: output)
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        #expect(!leftovers.contains(where: { $0.hasPrefix(".wpaste-zip-stage-") }))
    }

    @Test func failedCommitRestoresExistingDestinationFilesAndRemovesNewFiles() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-commit-rollback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let output = tempRoot.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let existingA = output.appendingPathComponent("a.txt")
        let keep = output.appendingPathComponent("keep.txt")
        try Data("OLD-A".utf8).write(to: existingA)
        try Data("KEEP".utf8).write(to: keep)
        let readOnlySub = output.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlySub, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlySub.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlySub.path) }
        let zipURL = tempRoot.appendingPathComponent("commit-fail.zip")
        try writeRawZip(entries: [
            RawZipEntry(name: "a.txt", storedData: Data("NEW-A".utf8), uncompressedData: Data("NEW-A".utf8), method: 0),
            RawZipEntry(name: "new.txt", storedData: Data("NEW-NEW".utf8), uncompressedData: Data("NEW-NEW".utf8), method: 0),
            RawZipEntry(name: "sub/b.txt", storedData: Data("NEW-B".utf8), uncompressedData: Data("NEW-B".utf8), method: 0)
        ], to: zipURL)

        #expect(throws: (any Error).self) {
            _ = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: output)
        }

        #expect(try String(contentsOf: existingA, encoding: .utf8) == "OLD-A")
        #expect(try String(contentsOf: keep, encoding: .utf8) == "KEEP")
        #expect(!FileManager.default.fileExists(atPath: output.appendingPathComponent("new.txt").path))
        #expect(!FileManager.default.fileExists(atPath: readOnlySub.appendingPathComponent("b.txt").path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        #expect(!leftovers.contains(where: { $0.hasPrefix(".wpaste-zip-stage-") }))
    }

    @Test func successfulCommitOverwritesExistingFilesAndRemovesBackups() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wpaste-zip-commit-ok-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let output = tempRoot.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let existingA = output.appendingPathComponent("a.txt")
        let keep = output.appendingPathComponent("keep.txt")
        try Data("OLD-A".utf8).write(to: existingA)
        try Data("KEEP".utf8).write(to: keep)
        let zipURL = tempRoot.appendingPathComponent("commit-ok.zip")
        try writeRawZip(entries: [
            RawZipEntry(name: "a.txt", storedData: Data("NEW-A".utf8), uncompressedData: Data("NEW-A".utf8), method: 0),
            RawZipEntry(name: "sub/b.txt", storedData: Data("NEW-B".utf8), uncompressedData: Data("NEW-B".utf8), method: 0)
        ], to: zipURL)

        let files = try ZipArchiveExtractor.extract(archiveURL: zipURL, to: output)

        #expect(try String(contentsOf: existingA, encoding: .utf8) == "NEW-A")
        #expect(try String(contentsOf: keep, encoding: .utf8) == "KEEP")
        #expect(try String(contentsOf: output.appendingPathComponent("sub/b.txt"), encoding: .utf8) == "NEW-B")
        #expect(files.count == 2)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        #expect(!leftovers.contains(where: { $0.hasPrefix(".wpaste-zip-stage-") }))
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

    private struct RawZipEntry {
        let name: String
        let storedData: Data
        let uncompressedData: Data
        let method: UInt16
        var crcOverride: UInt32? = nil
        var declaredSizeOverride: UInt32? = nil
    }

    private func writeStoredZip(
        entries: [(String, Data)],
        to url: URL,
        crcOverride: UInt32? = nil,
        declaredSizeOverride: UInt32? = nil
    ) throws {
        let raw = entries.map {
            RawZipEntry(
                name: $0.0,
                storedData: $0.1,
                uncompressedData: $0.1,
                method: 0,
                crcOverride: crcOverride,
                declaredSizeOverride: declaredSizeOverride
            )
        }
        try writeRawZip(entries: raw, to: url)
    }

    private func writeRawZip(entries: [RawZipEntry], to url: URL) throws {
        try buildRawZip(entries: entries).write(to: url)
    }

    private func buildRawZip(entries: [RawZipEntry]) -> Data {
        var archive = Data()
        var centralDirectory = Data()
        var offsets: [UInt32] = []
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            offsets.append(UInt32(archive.count))
            let crc = entry.crcOverride ?? ZipArchiveExtractor.crc32(entry.uncompressedData)
            let declaredSize = entry.declaredSizeOverride ?? UInt32(entry.uncompressedData.count)
            archive.appendLE(UInt32(0x0403_4B50))
            archive.appendLE(UInt16(20))
            archive.appendLE(UInt16(0x0800))
            archive.appendLE(entry.method)
            archive.appendLE(UInt16(0))
            archive.appendLE(UInt16(0))
            archive.appendLE(crc)
            archive.appendLE(UInt32(entry.storedData.count))
            archive.appendLE(declaredSize)
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0))
            archive.append(nameData)
            archive.append(entry.storedData)
        }
        let cdOffset = UInt32(archive.count)
        for (index, entry) in entries.enumerated() {
            let nameData = Data(entry.name.utf8)
            let crc = entry.crcOverride ?? ZipArchiveExtractor.crc32(entry.uncompressedData)
            let declaredSize = entry.declaredSizeOverride ?? UInt32(entry.uncompressedData.count)
            centralDirectory.appendLE(UInt32(0x0201_4B50))
            centralDirectory.appendLE(UInt16(20))
            centralDirectory.appendLE(UInt16(20))
            centralDirectory.appendLE(UInt16(0x0800))
            centralDirectory.appendLE(entry.method)
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(crc)
            centralDirectory.appendLE(UInt32(entry.storedData.count))
            centralDirectory.appendLE(declaredSize)
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt32(0))
            centralDirectory.appendLE(UInt32(offsets[index]))
            centralDirectory.append(nameData)
        }
        archive.append(centralDirectory)
        archive.appendLE(UInt32(0x0605_4B50))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt32(centralDirectory.count))
        archive.appendLE(UInt32(cdOffset))
        archive.appendLE(UInt16(0))
        return archive
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
