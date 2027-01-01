import Foundation

struct SharedImportResult: Equatable, Sendable {
    let clipboardText: String
    let summary: String
    let extractedDirectory: URL?
    let attachmentURLs: [URL]
}

struct SharedChatArchiveFormatter: Sendable {
    private static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "log", "json", "csv"
    ]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif"
    ]
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "webm"
    ]
    private static let audioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aac", "amr", "silk", "ogg", "flac"
    ]

    init() {}

    func importArchive(
        at archiveURL: URL,
        destinationRoot: URL,
        now: Date = .now
    ) throws -> SharedImportResult {
        let batchDirectory = makeImportDirectory(under: destinationRoot, now: now)
        do {
            let extractedFiles = try ZipArchiveExtractor.extract(
                archiveURL: archiveURL,
                to: batchDirectory
            )
            return formatExtractedFiles(extractedFiles, extractedDirectory: batchDirectory)
        } catch {
            try? FileManager.default.removeItem(at: batchDirectory)
            throw error
        }
    }

    func formatPlainText(_ text: String) -> SharedImportResult {
        let cleaned = cleanText(text)
        let count = cleaned.count
        return SharedImportResult(
            clipboardText: cleaned,
            summary: "已复制文本（\(count) 字）",
            extractedDirectory: nil,
            attachmentURLs: []
        )
    }

    func importFileURLs(
        _ urls: [URL],
        destinationRoot: URL,
        now: Date = .now
    ) throws -> SharedImportResult {
        if urls.count == 1, urls[0].pathExtension.lowercased() == "zip" {
            return try importArchive(at: urls[0], destinationRoot: destinationRoot, now: now)
        }

        let batchDirectory = makeImportDirectory(under: destinationRoot, now: now)
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: batchDirectory, withIntermediateDirectories: true)
            var copiedFiles: [URL] = []
            for url in urls {
                if url.pathExtension.lowercased() == "zip" {
                    let subDir = batchDirectory.appendingPathComponent(
                        url.deletingPathExtension().lastPathComponent,
                        isDirectory: true
                    )
                    let extracted = try ZipArchiveExtractor.extract(archiveURL: url, to: subDir)
                    copiedFiles.append(contentsOf: extracted)
                } else {
                    let targetURL = uniqueDestinationURL(
                        forFileNamed: url.lastPathComponent,
                        in: batchDirectory
                    )
                    try fileManager.copyItem(at: url, to: targetURL)
                    copiedFiles.append(targetURL)
                }
            }
            return formatExtractedFiles(copiedFiles, extractedDirectory: batchDirectory)
        } catch {
            try? fileManager.removeItem(at: batchDirectory)
            throw error
        }
    }

    func formatExtractedFiles(
        _ files: [URL],
        extractedDirectory: URL?
    ) -> SharedImportResult {
        var textFiles: [URL] = []
        var attachments: [URL] = []

        for fileURL in files {
            let ext = fileURL.pathExtension.lowercased()
            if Self.textExtensions.contains(ext) {
                textFiles.append(fileURL)
            } else {
                attachments.append(fileURL)
            }
        }

        textFiles.sort { lhs, rhs in
            let lhsPriority = transcriptPriority(for: lhs)
            let rhsPriority = transcriptPriority(for: rhs)
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }
            return lhs.path < rhs.path
        }
        attachments.sort { $0.path < $1.path }

        let decodedTexts: [(URL, String)] = textFiles.compactMap { url in
            guard let raw = decodeTextFile(at: url) else { return nil }
            let cleaned = cleanText(raw)
            return cleaned.isEmpty ? nil : (url, cleaned)
        }

        let textBody: String
        if decodedTexts.count == 1 {
            textBody = decodedTexts[0].1
        } else if decodedTexts.count > 1 {
            textBody = decodedTexts.map { url, content in
                "### \(url.lastPathComponent)\n\(content)"
            }.joined(separator: "\n\n")
        } else {
            textBody = ""
        }

        let attachmentBlock: String
        if attachments.isEmpty {
            attachmentBlock = ""
        } else {
            let lines = attachments.map { url in
                "- [\(attachmentLabel(for: url))] \(url.path)"
            }
            attachmentBlock = "附件（本地路径）：\n" + lines.joined(separator: "\n")
        }

        let clipboardText: String
        if !textBody.isEmpty && !attachmentBlock.isEmpty {
            clipboardText = "\(textBody)\n\n---\n\(attachmentBlock)"
        } else if !textBody.isEmpty {
            clipboardText = textBody
        } else {
            clipboardText = attachmentBlock
        }

        let summary: String
        if !textBody.isEmpty && !attachments.isEmpty {
            summary = "已复制聊天记录（\(textBody.count) 字，含 \(attachments.count) 个附件）"
        } else if !textBody.isEmpty {
            summary = "已复制聊天记录（\(textBody.count) 字）"
        } else {
            summary = "已复制 \(attachments.count) 个附件路径"
        }

        return SharedImportResult(
            clipboardText: clipboardText,
            summary: summary,
            extractedDirectory: extractedDirectory,
            attachmentURLs: attachments
        )
    }


    func merging(plainTexts: [String], into fileResult: SharedImportResult) -> SharedImportResult {
        let text = cleanText(plainTexts.joined(separator: "\n\n"))
        guard !text.isEmpty else { return fileResult }
        let combined: String
        if fileResult.clipboardText.isEmpty {
            combined = text
        } else {
            combined = "\(text)\n\n---\n\(fileResult.clipboardText)"
        }
        let attachmentCount = fileResult.attachmentURLs.count
        let summary: String
        if attachmentCount > 0 {
            summary = "已复制聊天记录（\(combined.count) 字，含 \(attachmentCount) 个附件）"
        } else {
            summary = "已复制聊天记录（\(combined.count) 字）"
        }
        return SharedImportResult(
            clipboardText: combined,
            summary: summary,
            extractedDirectory: fileResult.extractedDirectory,
            attachmentURLs: fileResult.attachmentURLs
        )
    }

    private func makeImportDirectory(under root: URL, now: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now)
        let suffix = String(UUID().uuidString.prefix(8))
        return root.appendingPathComponent("\(stamp)-\(suffix)", isDirectory: true)
    }

    private func uniqueDestinationURL(forFileNamed fileName: String, in directory: URL) -> URL {
        let fileManager = FileManager.default
        let initial = directory.appendingPathComponent(fileName)
        if !fileManager.fileExists(atPath: initial.path) {
            return initial
        }
        let stem = initial.deletingPathExtension().lastPathComponent
        let ext = initial.pathExtension
        for index in 2...999 {
            let candidateName = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return directory.appendingPathComponent("\(UUID().uuidString)-\(fileName)")
    }

    private func transcriptPriority(for url: URL) -> Int {
        switch url.pathExtension.lowercased() {
        case "txt": return 0
        case "md", "markdown": return 1
        default: return 2
        }
    }

    private func attachmentLabel(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if Self.imageExtensions.contains(ext) { return "图片" }
        if Self.videoExtensions.contains(ext) { return "视频" }
        if Self.audioExtensions.contains(ext) { return "音频" }
        return "文件"
    }

    private func decodeTextFile(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
            return gb
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func cleanText(_ raw: String) -> String {
        var text = raw
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")
        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
