import Compression
import Foundation

enum ZipArchiveError: LocalizedError, Equatable {
    case unreadableArchive
    case invalidArchiveFormat
    case unsupportedCompressionMethod(UInt16)
    case decompressionFailed(String)
    case emptyArchive
    case entryTooLarge(String)
    case tooManyEntries
    case checksumMismatch(String)
    case invalidEntrySize(String)

    var errorDescription: String? {
        switch self {
        case .unreadableArchive:
            return "无法读取分享的压缩包"
        case .invalidArchiveFormat:
            return "分享的文件不是有效的 ZIP 归档"
        case .unsupportedCompressionMethod(let method):
            return "不支持的 ZIP 压缩方式（\(method)）"
        case .decompressionFailed(let name):
            return "解压文件失败：\(name)"
        case .emptyArchive:
            return "压缩包内没有可提取的内容"
        case .entryTooLarge(let name):
            return "压缩包内文件过大：\(name)"
        case .tooManyEntries:
            return "压缩包内文件数量过多"
        case .checksumMismatch(let name):
            return "压缩包内文件校验失败：\(name)"
        case .invalidEntrySize(let name):
            return "压缩包内文件大小异常：\(name)"
        }
    }
}

enum ZipArchiveExtractor {
    struct Limits: Sendable {
        var maxEntryUncompressedSize: Int = 512 * 1024 * 1024
        var maxTotalUncompressedSize: Int = 1024 * 1024 * 1024
        var maxEntryCount: Int = 4096

        static let standard = Limits()
    }

    static let maxEntryUncompressedSize = Limits.standard.maxEntryUncompressedSize
    static let maxTotalUncompressedSize = Limits.standard.maxTotalUncompressedSize
    static let maxEntryCount = Limits.standard.maxEntryCount
    private static let inflateChunkSize = 64 * 1024

    private static let eocdSignature: UInt32 = 0x0605_4B50
    private static let centralDirSignature: UInt32 = 0x0201_4B50
    private static let localHeaderSignature: UInt32 = 0x0403_4B50

    static func extract(
        archiveURL: URL,
        to destinationDirectory: URL,
        limits: Limits = .standard
    ) throws -> [URL] {
        guard let data = try? Data(contentsOf: archiveURL) else {
            throw ZipArchiveError.unreadableArchive
        }
        return try extract(data: data, to: destinationDirectory, limits: limits)
    }

    static func extract(
        data: Data,
        to destinationDirectory: URL,
        limits: Limits = .standard
    ) throws -> [URL] {
        guard data.count >= 22 else {
            throw ZipArchiveError.invalidArchiveFormat
        }

        let eocdOffset = try findEndOfCentralDirectory(in: data)
        let entryCount = Int(data.readLE(UInt16.self, at: eocdOffset + 10))
        let centralDirSize = Int(data.readLE(UInt32.self, at: eocdOffset + 12))
        let centralDirOffset = Int(data.readLE(UInt32.self, at: eocdOffset + 16))

        guard entryCount <= limits.maxEntryCount else {
            throw ZipArchiveError.tooManyEntries
        }
        guard centralDirOffset >= 0,
              centralDirSize >= 0,
              centralDirOffset + centralDirSize <= data.count else {
            throw ZipArchiveError.invalidArchiveFormat
        }

        let fileManager = FileManager.default
        let destination = destinationDirectory.standardizedFileURL
        let destinationExisted = fileManager.fileExists(atPath: destination.path)
        let stagingParent = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: stagingParent, withIntermediateDirectories: true)
        let staging = stagingParent.appending(path: ".wpaste-zip-stage-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        var stagedRelativePaths: [String] = []
        var stagedPathSet: Set<String> = []
        var committedRecords: [(target: URL, backup: URL?)] = []
        var createdDirectories: [URL] = []
        let backupRoot = staging.appending(path: ".backup", directoryHint: .isDirectory)

        do {
            var cursor = centralDirOffset
            var totalUncompressedSize = 0

            for _ in 0..<entryCount {
                guard cursor + 46 <= centralDirOffset + centralDirSize else {
                    throw ZipArchiveError.invalidArchiveFormat
                }
                guard data.readLE(UInt32.self, at: cursor) == centralDirSignature else {
                    throw ZipArchiveError.invalidArchiveFormat
                }

                let compressionMethod = data.readLE(UInt16.self, at: cursor + 10)
                let expectedCRC = data.readLE(UInt32.self, at: cursor + 16)
                let compressedSize = Int(data.readLE(UInt32.self, at: cursor + 20))
                let uncompressedSize = Int(data.readLE(UInt32.self, at: cursor + 24))
                let fileNameLength = Int(data.readLE(UInt16.self, at: cursor + 28))
                let extraFieldLength = Int(data.readLE(UInt16.self, at: cursor + 30))
                let commentLength = Int(data.readLE(UInt16.self, at: cursor + 32))
                let localHeaderOffset = Int(data.readLE(UInt32.self, at: cursor + 42))

                let nameStart = cursor + 46
                let nameEnd = nameStart + fileNameLength
                guard nameEnd <= centralDirOffset + centralDirSize else {
                    throw ZipArchiveError.invalidArchiveFormat
                }

                let nameData = data.subdata(in: nameStart..<nameEnd)
                let rawName = decodeFileName(nameData)

                cursor = nameEnd + extraFieldLength + commentLength

                guard let relativePath = sanitizedRelativePath(rawName) else {
                    continue
                }

                // Reject absurd or overflowing declared sizes before allocating or
                // decoding anything based on untrusted archive headers.
                guard uncompressedSize >= 0, uncompressedSize <= limits.maxEntryUncompressedSize else {
                    throw ZipArchiveError.entryTooLarge(relativePath)
                }
                guard compressedSize >= 0 else {
                    throw ZipArchiveError.invalidEntrySize(relativePath)
                }
                let (newTotal, overflow) = totalUncompressedSize.addingReportingOverflow(uncompressedSize)
                guard !overflow, newTotal <= limits.maxTotalUncompressedSize else {
                    throw ZipArchiveError.entryTooLarge(relativePath)
                }

                let fileData = try extractEntryPayload(
                    from: data,
                    localHeaderOffset: localHeaderOffset,
                    compressionMethod: compressionMethod,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    entryName: relativePath
                )
                guard fileData.count == uncompressedSize else {
                    throw ZipArchiveError.invalidEntrySize(relativePath)
                }
                guard crc32(fileData) == expectedCRC else {
                    throw ZipArchiveError.checksumMismatch(relativePath)
                }
                totalUncompressedSize = newTotal

                let stagedURL = staging.appendingPathComponent(relativePath).standardizedFileURL
                guard stagedURL.path.hasPrefix(staging.path + "/") else {
                    continue
                }

                try fileManager.createDirectory(
                    at: stagedURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try fileData.write(to: stagedURL, options: .atomic)
                if stagedPathSet.insert(relativePath).inserted {
                    stagedRelativePaths.append(relativePath)
                }
            }

            if stagedRelativePaths.isEmpty {
                throw ZipArchiveError.emptyArchive
            }

            if !destinationExisted {
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: destination)
                }
                try fileManager.moveItem(at: staging, to: destination)
                return stagedRelativePaths
                    .map { destination.appendingPathComponent($0).standardizedFileURL }
                    .sorted { $0.path < $1.path }
            }

            for relativePath in stagedRelativePaths {
                let source = staging.appendingPathComponent(relativePath).standardizedFileURL
                let target = destination.appendingPathComponent(relativePath).standardizedFileURL
                guard target.path.hasPrefix(destination.path + "/") else { continue }
                let parent = target.deletingLastPathComponent()
                for directory in missingDirectories(for: parent, fileManager: fileManager) {
                    try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
                    createdDirectories.append(directory)
                }
                var backupURL: URL?
                if fileManager.fileExists(atPath: target.path) {
                    // Move any existing file aside before replacing it so a
                    // later commit failure can restore the original contents.
                    let backup = backupRoot.appendingPathComponent(relativePath).standardizedFileURL
                    guard backup.path.hasPrefix(backupRoot.path + "/") else { continue }
                    try fileManager.createDirectory(
                        at: backup.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try fileManager.moveItem(at: target, to: backup)
                    backupURL = backup
                }
                do {
                    try fileManager.moveItem(at: source, to: target)
                    committedRecords.append((target, backupURL))
                } catch {
                    if let backupURL {
                        try? fileManager.moveItem(at: backupURL, to: target)
                    }
                    throw error
                }
            }
            try? fileManager.removeItem(at: staging)
            return committedRecords.map(\.target).sorted { $0.path < $1.path }
        } catch {
            for record in committedRecords.reversed() {
                if fileManager.fileExists(atPath: record.target.path) {
                    try? fileManager.removeItem(at: record.target)
                }
                if let backup = record.backup, fileManager.fileExists(atPath: backup.path) {
                    try? fileManager.moveItem(at: backup, to: record.target)
                }
            }
            for directory in createdDirectories.reversed() {
                if let contents = try? fileManager.contentsOfDirectory(atPath: directory.path), contents.isEmpty {
                    try? fileManager.removeItem(at: directory)
                }
            }
            try? fileManager.removeItem(at: staging)
            if !destinationExisted {
                try? fileManager.removeItem(at: destination)
            }
            throw error
        }
    }

    private static func missingDirectories(for directory: URL, fileManager: FileManager) -> [URL] {
        var missing: [URL] = []
        var current = directory.standardizedFileURL
        while !fileManager.fileExists(atPath: current.path) {
            missing.append(current)
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return missing.reversed()
    }

    private static func findEndOfCentralDirectory(in data: Data) throws -> Int {
        let minOffset = max(0, data.count - 65_557)
        var offset = data.count - 22
        while offset >= minOffset {
            if data.readLE(UInt32.self, at: offset) == eocdSignature {
                return offset
            }
            offset -= 1
        }
        throw ZipArchiveError.invalidArchiveFormat
    }

    private static func extractEntryPayload(
        from data: Data,
        localHeaderOffset: Int,
        compressionMethod: UInt16,
        compressedSize: Int,
        uncompressedSize: Int,
        entryName: String
    ) throws -> Data {
        guard localHeaderOffset >= 0, localHeaderOffset + 30 <= data.count else {
            throw ZipArchiveError.invalidArchiveFormat
        }
        guard data.readLE(UInt32.self, at: localHeaderOffset) == localHeaderSignature else {
            throw ZipArchiveError.invalidArchiveFormat
        }

        let localNameLength = Int(data.readLE(UInt16.self, at: localHeaderOffset + 26))
        let localExtraLength = Int(data.readLE(UInt16.self, at: localHeaderOffset + 28))
        let payloadStart = localHeaderOffset + 30 + localNameLength + localExtraLength
        let payloadEnd = payloadStart + compressedSize

        guard payloadStart >= 0, payloadEnd <= data.count else {
            throw ZipArchiveError.invalidArchiveFormat
        }

        let compressedData = data.subdata(in: payloadStart..<payloadEnd)

        switch compressionMethod {
        case 0:
            guard compressedData.count == uncompressedSize else {
                throw ZipArchiveError.invalidEntrySize(entryName)
            }
            return compressedData
        case 8:
            if uncompressedSize == 0 && compressedData.isEmpty {
                return Data()
            }
            return try inflateRawDeflate(
                compressedData,
                maxOutputSize: uncompressedSize,
                entryName: entryName
            )
        default:
            throw ZipArchiveError.unsupportedCompressionMethod(compressionMethod)
        }
    }

    private static func inflateRawDeflate(
        _ compressed: Data,
        maxOutputSize: Int,
        entryName: String
    ) throws -> Data {
        guard maxOutputSize >= 0 else {
            throw ZipArchiveError.invalidEntrySize(entryName)
        }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipArchiveError.decompressionFailed(entryName)
        }
        defer { compression_stream_destroy(stream) }

        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: inflateChunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        try compressed.withUnsafeBytes { raw in
            guard let srcBase = raw.bindMemory(to: UInt8.self).baseAddress else {
                throw ZipArchiveError.decompressionFailed(entryName)
            }
            stream.pointee.src_ptr = srcBase
            stream.pointee.src_size = compressed.count
            while true {
                stream.pointee.dst_ptr = dstBuffer
                stream.pointee.dst_size = inflateChunkSize
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = inflateChunkSize - stream.pointee.dst_size
                if produced > 0 {
                    guard produced <= maxOutputSize - output.count else {
                        throw ZipArchiveError.invalidEntrySize(entryName)
                    }
                    output.append(dstBuffer, count: produced)
                }
                switch status {
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && stream.pointee.src_size == 0 {
                        throw ZipArchiveError.decompressionFailed(entryName)
                    }
                    continue
                case COMPRESSION_STATUS_END:
                    return
                default:
                    throw ZipArchiveError.decompressionFailed(entryName)
                }
            }
        }
        return output
    }

    private static func decodeFileName(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
            return gb
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func sanitizedRelativePath(_ rawName: String) -> String? {
        let normalized = rawName.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty, !normalized.hasSuffix("/") else {
            return nil
        }
        if normalized.hasPrefix("/") {
            return nil
        }
        let components = normalized.split(separator: "/").map(String.init)
        guard !components.isEmpty else {
            return nil
        }
        if components.contains("..") || components.contains(".") {
            return nil
        }
        if components.first == "__MACOSX" || components.last == ".DS_Store" {
            return nil
        }
        return components.joined(separator: "/")
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
            }
            return value
        }
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { raw in
            for byte in raw {
                crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    func readLE<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        var value: T = 0
        _ = Swift.withUnsafeMutableBytes(of: &value) { target in
            copyBytes(to: target, from: offset..<(offset + MemoryLayout<T>.size))
        }
        return T(littleEndian: value)
    }
}
