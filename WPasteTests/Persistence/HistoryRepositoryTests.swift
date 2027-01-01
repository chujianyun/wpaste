import Foundation
import Testing
@testable import WPaste

@MainActor
struct HistoryRepositoryTests {
    private let source = ClipboardSource(bundleIdentifier: "com.apple.TextEdit", name: "文本编辑")

    @Test func duplicateFingerprintUpdatesExistingItemAndMovesItFirst() throws {
        let repository = try HistoryRepository.inMemory()
        let start = Date(timeIntervalSince1970: 1_000)
        _ = try repository.upsert(payload: .text("first"), fingerprint: "same", source: source, at: start)
        _ = try repository.upsert(payload: .text("other"), fingerprint: "other", source: source, at: start.addingTimeInterval(1))
        _ = try repository.upsert(payload: .text("first updated"), fingerprint: "same", source: source, at: start.addingTimeInterval(2))

        let items = try repository.items()
        #expect(items.count == 2)
        #expect(items.map(\.fingerprint) == ["same", "other"])
        #expect(items.first?.payload == .text("first updated"))
    }

    @Test func sevenDayRetentionRemovesOnlyExpiredItems() throws {
        let repository = try HistoryRepository.inMemory()
        let now = Date(timeIntervalSince1970: 1_000_000)
        _ = try repository.upsert(payload: .text("expired"), fingerprint: "old", source: source, at: now.addingTimeInterval(-604_801))
        _ = try repository.upsert(payload: .text("kept"), fingerprint: "new", source: source, at: now.addingTimeInterval(-604_799))

        let removed = try repository.cleanExpired(retention: .sevenDays, now: now)

        #expect(removed == 1)
        #expect(try repository.items().map(\.fingerprint) == ["new"])
    }

    @Test func foreverRetentionDoesNotDeleteItems() throws {
        let repository = try HistoryRepository.inMemory()
        _ = try repository.upsert(payload: .text("kept"), fingerprint: "kept", source: source, at: .distantPast)
        #expect(try repository.cleanExpired(retention: .forever, now: .now) == 0)
        #expect(try repository.items().count == 1)
    }

    @Test func touchingItemRefreshesRecencyAndMovesItFirst() throws {
        let repository = try HistoryRepository.inMemory()
        let start = Date(timeIntervalSince1970: 1_000)
        let first = try repository.upsert(payload: .text("first"), fingerprint: "first", source: source, at: start)
        _ = try repository.upsert(payload: .text("second"), fingerprint: "second", source: source, at: start.addingTimeInterval(10))
        let touchedAt = start.addingTimeInterval(20)

        let touched = try repository.touch(id: first.id, at: touchedAt)

        #expect(touched?.id == first.id)
        #expect(touched?.lastUsedAt == touchedAt)
        let items = try repository.items()
        #expect(items.map(\.fingerprint) == ["first", "second"])
        #expect(items.first?.lastUsedAt == touchedAt)
    }

    @Test func pinnedItemsAreExemptFromRetentionCleanup() throws {
        let repository = try HistoryRepository.inMemory()
        let now = Date(timeIntervalSince1970: 2_000_000)
        let old = now.addingTimeInterval(-700_000)
        let pinned = try repository.upsert(payload: .text("pinned"), fingerprint: "pinned", source: source, at: old)
        _ = try repository.upsert(payload: .text("expired"), fingerprint: "expired", source: source, at: old)
        _ = try repository.upsert(payload: .text("fresh"), fingerprint: "fresh", source: source, at: now)
        let board = try repository.createPinboard(name: "Favorites")
        try repository.add(itemID: pinned.id, toPinboard: board.id)

        let removed = try repository.cleanExpired(retention: .sevenDays, now: now)

        #expect(removed == 1)
        #expect(try repository.items().map(\.fingerprint) == ["fresh", "pinned"])
        #expect(try repository.itemIDs(inPinboard: board.id) == [pinned.id])
    }

    @Test func pinboardOrderRemainsUniqueAfterDeletingMiddleBoard() throws {
        let repository = try HistoryRepository.inMemory()
        let store = PinboardStore(repository: repository)
        _ = try store.create(name: "A")
        let b = try store.create(name: "B")
        _ = try store.create(name: "C")
        try store.delete(id: b.id)
        _ = try store.create(name: "D")
        _ = try store.create(name: "E")

        let boards = try repository.pinboards()
        #expect(boards.count == 4)
        #expect(Set(boards.map(\.order)).count == boards.count)
        #expect(boards.map(\.name) == ["A", "C", "D", "E"])
    }

    @Test func pinboardRejectsBlankNames() throws {
        let repository = try HistoryRepository.inMemory()
        #expect(throws: PersistenceError.invalidPinboardName) {
            try repository.createPinboard(name: "   ")
        }
        let board = try repository.createPinboard(name: "  Work  ")
        #expect(board.name == "Work")
        #expect(throws: PersistenceError.invalidPinboardName) {
            try repository.renamePinboard(id: board.id, name: "\n  ")
        }
        #expect(try repository.pinboards().map(\.name) == ["Work"])
    }

    @Test func removeOrphanImagesDeletesOnlyUnreferencedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageFileStore(rootDirectory: root)
        let repository = try HistoryRepository.inMemory(imageFileStore: store)
        let referenced = try repository.upsert(
            candidate: ParsedClipboard(
                payload: .image(.init(width: 1, height: 1, relativePath: "")),
                source: source,
                imageData: Data([1, 2, 3])
            ),
            fingerprint: "referenced-image"
        )
        guard case let .image(referencedMetadata) = referenced.payload else {
            Issue.record("Expected image")
            return
        }
        let orphanRelativePath = try store.save(Data([9, 9]), fileExtension: "png")

        try repository.removeOrphanImages()

        #expect(!store.exists(relativePath: orphanRelativePath))
        #expect(store.exists(relativePath: referencedMetadata.relativePath))
    }

    @Test func addRejectsMissingItemOrPinboard() throws {
        let repository = try HistoryRepository.inMemory()
        let item = try repository.upsert(payload: .text("value"), fingerprint: "value", source: source)
        let board = try repository.createPinboard(name: "Board")

        #expect(throws: PersistenceError.missingItemOrPinboard) {
            try repository.add(itemID: UUID(), toPinboard: board.id)
        }
        #expect(throws: PersistenceError.missingItemOrPinboard) {
            try repository.add(itemID: item.id, toPinboard: UUID())
        }
        #expect(try repository.itemIDs(inPinboard: board.id).isEmpty)
    }

    @Test func clearPropagatesImageCleanupFailureButRemovesAllDatabaseRecords() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageFileStore(rootDirectory: root)
        let repository = try HistoryRepository.inMemory(imageFileStore: store)
        let item = try repository.upsert(
            candidate: ParsedClipboard(
                payload: .image(.init(width: 1, height: 1, relativePath: "")),
                source: source,
                imageData: Data([1, 2, 3])
            ),
            fingerprint: "image-clear-failure"
        )
        guard case let .image(metadata) = item.payload else {
            Issue.record("Expected image")
            return
        }
        let imagesDirectory = root.appending(path: "Images", directoryHint: .isDirectory)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: imagesDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: imagesDirectory.path) }

        #expect(throws: CleanupError.self) {
            try repository.clear()
        }
        #expect(try repository.items().isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: metadata.relativePath).path))
    }
}

