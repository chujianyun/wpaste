import AppKit
import Foundation
import ImageIO

@MainActor
protocol PasteboardReading: AnyObject {
    var changeCount: Int { get }
    func snapshot() -> PasteboardSnapshot?
}

@MainActor
final class InactivePasteboardClient: PasteboardReading {
    let isInactive = true
    var changeCount: Int { 0 }

    func snapshot() -> PasteboardSnapshot? { nil }
}

@MainActor
final class SystemPasteboardClient: PasteboardReading {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int { pasteboard.changeCount }

    func snapshot() -> PasteboardSnapshot? {
        let app = NSWorkspace.shared.frontmostApplication
        let source = ClipboardSource(
            bundleIdentifier: app?.bundleIdentifier,
            name: app?.localizedName ?? "未知应用"
        )
        let fileURLs = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        let imageData = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
        let imageSize = imageData.flatMap(Self.pixelSize(for:))
        let declaredTypes = Set((pasteboard.types ?? []).map(\.rawValue))
        return PasteboardSnapshot(
            fileURLs: fileURLs,
            imageData: imageData,
            imageSize: imageSize,
            urlString: pasteboard.string(forType: .URL),
            text: pasteboard.string(forType: .string),
            declaredTypes: declaredTypes,
            source: source
        )
    }

    /// Reads true pixel dimensions instead of NSImage.size, which is expressed
    /// in points and halves the dimensions of Retina (144 DPI) images.
    private static func pixelSize(for data: Data) -> PixelSize? {
        if let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 {
            return PixelSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return PixelSize(width: width, height: height)
    }
}
