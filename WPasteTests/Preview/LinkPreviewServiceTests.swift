import Foundation
import Testing
@testable import WPaste

@MainActor
struct LinkPreviewServiceTests {
    @Test func disabledPreviewDoesNotFetch() async {
        var fetchCount = 0
        let service = LinkPreviewService { url in
            fetchCount += 1
            return LinkPreview(title: "Example", originalURL: url)
        }
        let url = URL(string: "https://example.com")!

        let preview = await service.preview(for: url, enabled: false)

        #expect(preview == nil)
        #expect(fetchCount == 0)
    }

    @Test func cacheReusesPreviewAndClearCacheForcesRefetch() async {
        let url = URL(string: "https://example.com")!
        var fetchCount = 0
        let service = LinkPreviewService { requestedURL in
            fetchCount += 1
            return LinkPreview(title: "Title \(fetchCount)", originalURL: requestedURL)
        }

        let first = await service.preview(for: url, enabled: true)
        let second = await service.preview(for: url, enabled: true)
        #expect(first?.title == "Title 1")
        #expect(second?.title == "Title 1")
        #expect(fetchCount == 1)
        #expect(service.cachedPreviewCount == 1)

        service.clearCache()

        #expect(service.cachedPreviewCount == 0)
        let third = await service.preview(for: url, enabled: true)
        #expect(third?.title == "Title 2")
        #expect(fetchCount == 2)
    }

    @Test func failedFetchIsNotCached() async {
        let url = URL(string: "https://example.com/fail")!
        var fetchCount = 0
        let service = LinkPreviewService { _ in
            fetchCount += 1
            return nil
        }
        #expect(await service.preview(for: url, enabled: true) == nil)
        #expect(await service.preview(for: url, enabled: true) == nil)
        #expect(fetchCount == 2)
        #expect(service.cachedPreviewCount == 0)
    }
}
