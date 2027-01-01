import Foundation
import LinkPresentation

struct LinkPreview: Sendable {
    let title: String?
    let originalURL: URL
}

@MainActor
final class LinkPreviewService {
    typealias MetadataFetcher = @MainActor (URL) async -> LinkPreview?

    private var cache: [URL: LinkPreview] = [:]
    private let fetchMetadata: MetadataFetcher

    init(fetchMetadata: MetadataFetcher? = nil) {
        self.fetchMetadata = fetchMetadata ?? Self.defaultFetchMetadata
    }

    func preview(for url: URL, enabled: Bool) async -> LinkPreview? {
        guard enabled else { return nil }
        if let cached = cache[url] { return cached }
        guard let preview = await fetchMetadata(url) else { return nil }
        cache[url] = preview
        return preview
    }

    func clearCache() {
        cache.removeAll()
    }

    var cachedPreviewCount: Int { cache.count }

    private static func defaultFetchMetadata(for url: URL) async -> LinkPreview? {
        let provider = LPMetadataProvider()
        guard let metadata = try? await provider.startFetchingMetadata(for: url) else { return nil }
        return LinkPreview(title: metadata.title, originalURL: metadata.originalURL ?? url)
    }
}
