import Compression
import Foundation

enum ZipArchiveError: LocalizedError, Equatable {
    case unreadableArchive
    case invalidArchiveFormat
    case unsupportedCompressionMethod(UInt16)
    case decompressionFailed(String)
    case emptyArchive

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
        }
    }
}

enum ZipArchiveExtractor {
    private static let eocdSignature: UInt32 = 0x0605_4B50
    private static let centralDirSignature: UInt32 = 0x0201_4B50
    private static let localHeaderSignature: UInt32 = 0x0403_4B50

    static func extract(archiveURL: URL, to destinationDirectory: URL) throws -> [URL] {
        guard let data = try? Data(contentsOf: archiveURL) else {
            throw ZipArchiveError.unreadableArchive
        }
        return try extract(data: data, to: destinationDirectory)
    }

    static func extract(data: Data, to destinationDirectory: URL) throws -> [URL] {
        guard data.count >= 22 else {
            throw ZipArchiveError.invalidArchiveFormat
        }

        let eocdOffset = try findEndOfCentralDirectory(in: data)
        let entryCount = Int(data.readLE(UInt16.self, at: eocdOffset + 10))
        let centralDirSize = Int(data.readLE(UInt32.self, at: eocdOffset + 12))
        let centralDirOffset = Int(data.readLE(UInt32.self, at: eocdOffset + 16))

        guard centralDirOffset >= 0,
              centralDirSize >= 0,
              centralDirOffset + centralDirSize <= data.count else {
            throw ZipArchiveError.invalidArchiveFormat
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let canonicalDestination = destinationDirectory.standardizedFileURL

        var cursor = centralDirOffset
        var extractedURLs: [URL] = []

        for _ in 0..<entryCount {
            guard cursor + 46 <= centralDirOffset + centralDirSize else {
                throw ZipArchiveError.invalidArchiveFormat
            }
            guard data.readLE(UInt32.self, at: cursor) == centralDirSignature else {
                throw ZipArchiveError.invalidArchiveFormat
            }

            let compressionMethod = data.readLE(UInt16.self, at: cursor + 10)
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

            let fileData = try extractEntryPayload(
                from: data,
                localHeaderOffset: localHeaderOffset,
                compressionMethod: compressionMethod,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                entryName: relativePath
            )

            let outputURL = canonicalDestination.appendingPathComponent(relativePath).standardizedFileURL
            guard outputURL.path.hasPrefix(canonicalDestination.path + "/") else {
                continue
            }

            try fileManager.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileData.write(to: outputURL, options: .atomic)
            extractedURLs.append(outputURL)
        }

        if extractedURLs.isEmpty {
            throw ZipArchiveError.emptyArchive
        }

        return extractedURLs.sorted { $0.path < $1.path }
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
            return compressedData
        case 8:
            if uncompressedSize == 0 && compressedData.isEmpty {
                return Data()
            }
            return try inflateRawDeflate(
                compressedData,
                expectedSize: max(uncompressedSize, compressedData.count * 4),
                entryName: entryName
            )
        default:
            throw ZipArchiveError.unsupportedCompressionMethod(compressionMethod)
        }
    }

    private static func inflateRawDeflate(
        _ compressed: Data,
        expectedSize: Int,
        entryName: String
    ) throws -> Data {
        var capacity = max(expectedSize, 1024)
        for _ in 0..<6 {
            var destination = Data(count: capacity)
            let decodedCount: Int = destination.withUnsafeMutableBytes { dstBuffer in
                compressed.withUnsafeBytes { srcBuffer in
                    guard let dstPtr = dstBuffer.bindMemory(to: UInt8.self).baseAddress,
                          let srcPtr = srcBuffer.bindMemory(to: UInt8.self).baseAddress else {
                        return 0
                    }
                    return compression_decode_buffer(
                        dstPtr,
                        capacity,
                        srcPtr,
                        compressed.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            if decodedCount > 0 && decodedCount < capacity {
                destination.count = decodedCount
                return destination
            }
            if decodedCount == capacity && capacity == expectedSize {
                // Verify if exact fit or needs more space by retrying once with larger buffer.
                capacity *= 2
                continue
            }
            if decodedCount == 0 {
                throw ZipArchiveError.decompressionFailed(entryName)
            }
            capacity *= 2
        }
        throw ZipArchiveError.decompressionFailed(entryName)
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
