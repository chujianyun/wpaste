import AppKit
import Testing
@testable import WPaste

@MainActor
struct ClipboardMonitorTests {
    private let source = ClipboardSource(bundleIdentifier: "com.apple.TextEdit", name: "文本编辑")

    @Test func capturesExactlyOnceForEachChangeCount() throws {
        let pasteboard = FakePasteboardClient(snapshot: .init(text: "hello", source: source))
        let repository = try HistoryRepository.inMemory()
        let monitor = ClipboardMonitor(pasteboard: pasteboard, repository: repository) { .default }

        try monitor.pollOnce(now: Date(timeIntervalSince1970: 100))
        #expect(try repository.items().isEmpty)

        pasteboard.changeCount = 1
        try monitor.pollOnce(now: Date(timeIntervalSince1970: 101))
        try monitor.pollOnce(now: Date(timeIntervalSince1970: 102))
        #expect(try repository.items().count == 1)
    }

    @Test func privacyFilteringHappensBeforePersistence() throws {
        let pasteboard = FakePasteboardClient(snapshot: .init(
            text: "secret",
            declaredTypes: ["org.nspasteboard.ConcealedType"],
            source: source
        ))
        let repository = try HistoryRepository.inMemory()
        let monitor = ClipboardMonitor(pasteboard: pasteboard, repository: repository) { .default }
        pasteboard.changeCount = 1

        try monitor.pollOnce()

        #expect(try repository.items().isEmpty)
    }

    @Test func appWriteSuppressionSkipsMatchingNextCapture() throws {
        let pasteboard = FakePasteboardClient(snapshot: .init(text: "self write", source: source))
        let repository = try HistoryRepository.inMemory()
        let monitor = ClipboardMonitor(pasteboard: pasteboard, repository: repository) { .default }
        let payload = ClipboardPayload.text("self write")
        let now = Date(timeIntervalSince1970: 200)
        monitor.suppressNextWrite(fingerprint: ContentFingerprint.make(for: payload), until: now.addingTimeInterval(2))
        pasteboard.changeCount = 1

        try monitor.pollOnce(now: now)

        #expect(try repository.items().isEmpty)
    }

    @Test func restoringNamedImageDoesNotCreateFileHistoryEntry() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageFileStore(rootDirectory: root)
        let repository = try HistoryRepository.inMemory(imageFileStore: store)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let bitmap = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        let data = try #require(bitmap.representation(using: .tiff, properties: [:]))
        let item = try repository.upsert(candidate: .init(
            payload: .image(.init(width: 1, height: 1, relativePath: "")),
            source: source, imageData: data
        ), fingerprint: ContentFingerprint.make(forImageData: data))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var settings = AppSettings.default
        settings.ignoreSensitiveContent = false
        settings.ignoreTransientContent = false
        let monitor = ClipboardMonitor(
            pasteboard: SystemPasteboardClient(pasteboard: pasteboard), repository: repository
        ) { settings }
        let writer = SystemPasteboardWriter(
            pasteboard: pasteboard, applicationSupportDirectory: root,
            imageExportDirectory: root.appending(path: "Exports")
        )

        #expect(writer.write(item.payload, asPlainText: false))
        try monitor.pollOnce()

        #expect(try repository.items() == [item])
    }

    @Test func plainTextPastingURLImageAndFileStaysSuppressed() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageFileStore(rootDirectory: root)
        let repository = try HistoryRepository.inMemory(imageFileStore: store)
        let url = URL(string: "https://example.com/plain")!
        let urlItem = try repository.upsert(
            payload: .url(url),
            fingerprint: ContentFingerprint.make(for: .url(url)),
            source: source
        )

        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        let bitmap = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        let imageData = try #require(bitmap.representation(using: .png, properties: [:]))
        let imageItem = try repository.upsert(
            candidate: ParsedClipboard(
                payload: .image(.init(width: 2, height: 1, relativePath: "")),
                source: source,
                imageData: imageData
            ),
            fingerprint: ContentFingerprint.make(forImageData: imageData)
        )
        let fileURL = root.appending(path: "note.txt")
        try Data("hello".utf8).write(to: fileURL)
        let filesPayload = ClipboardPayload.files([.init(path: fileURL.path, displayName: "note.txt")])
        let fileItem = try repository.upsert(
            payload: filesPayload,
            fingerprint: ContentFingerprint.make(for: filesPayload),
            source: source
        )

        for item in [urlItem, imageItem, fileItem] {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let writer = SystemPasteboardWriter(
                pasteboard: pasteboard,
                applicationSupportDirectory: root,
                imageExportDirectory: root.appending(path: "Exports")
            )
            let monitor = ClipboardMonitor(
                pasteboard: SystemPasteboardClient(pasteboard: pasteboard),
                repository: repository
            ) {
                var settings = AppSettings.default
                settings.ignoreSensitiveContent = false
                settings.ignoreTransientContent = false
                return settings
            }
            let coordinator = PasteCoordinator(
                pasteboard: writer,
                accessibility: RecordingAccessibilityStub(trusted: true),
                closeOverlay: {},
                suppressWrite: { fingerprints, until in
                    monitor.suppressNextWrite(fingerprints: fingerprints, until: until)
                }
            )
            let before = try repository.items().count
            let result = coordinator.paste(item: item, mode: .copyOnly(plainText: true), target: nil)
            #expect(result == .copied)
            try monitor.pollOnce(now: Date().addingTimeInterval(0.1))
            let items = try repository.items()
            #expect(items.count == before)
            #expect(items.contains(where: { $0.id == item.id }))
        }
    }

    @Test func persistenceFailureRetriesAndReportsThrottledError() throws {
        let pasteboard = FakePasteboardClient(snapshot: .init(text: "retry item", source: source))
        let repository = try HistoryRepository.inMemory()
        var attempts = 0
        var errors: [Error] = []
        struct SimulatedFailure: Error {}
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            repository: repository,
            settings: { .default },
            errorHandler: { errors.append($0) },
            persist: { _, _, _ in
                attempts += 1
                if attempts == 1 { throw SimulatedFailure() }
            }
        )
        pasteboard.changeCount = 1

        #expect(throws: Error.self) {
            try monitor.pollOnce(now: Date(timeIntervalSince1970: 100))
        }
        #expect(attempts == 1)
        #expect(errors.count == 1)

        // Same changeCount must be retried because lastChangeCount was not advanced.
        try monitor.pollOnce(now: Date(timeIntervalSince1970: 101))
        #expect(attempts == 2)
        #expect(errors.count == 1)

        // A third poll with the same changeCount is a no-op after success.
        try monitor.pollOnce(now: Date(timeIntervalSince1970: 102))
        #expect(attempts == 2)
    }

    @Test func persistenceFailureReportsOnlyOnceWithinThrottleWindow() throws {
        let pasteboard = FakePasteboardClient(snapshot: .init(text: "retry item", source: source))
        let repository = try HistoryRepository.inMemory()
        var errors: [Error] = []
        struct SimulatedFailure: Error {}
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            repository: repository,
            settings: { .default },
            errorHandler: { errors.append($0) },
            persist: { _, _, _ in throw SimulatedFailure() }
        )
        pasteboard.changeCount = 1
        #expect(throws: Error.self) { try monitor.pollOnce(now: Date(timeIntervalSince1970: 100)) }
        #expect(throws: Error.self) { try monitor.pollOnce(now: Date(timeIntervalSince1970: 101)) }
        #expect(errors.count == 1)
        #expect(throws: Error.self) { try monitor.pollOnce(now: Date(timeIntervalSince1970: 106)) }
        #expect(errors.count == 2)
    }

    @Test func ignoredAppCandidateDuringPollingWindowIsRejected() throws {
        let allowed = ClipboardSource(bundleIdentifier: "com.example.allowed", name: "Allowed")
        let ignored = ClipboardSource(bundleIdentifier: "com.example.ignored", name: "Ignored")
        let pasteboard = FakePasteboardClient(snapshot: .init(text: "secret from ignored app", source: allowed))
        let repository = try HistoryRepository.inMemory()
        var settings = AppSettings.default
        settings.ignoredBundleIdentifiers = ["com.example.ignored"]
        let tracker = FakeSourceTracker(current: allowed, candidates: [allowed, ignored])
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            repository: repository,
            settings: { settings },
            sourceTracker: tracker
        )
        pasteboard.changeCount = 1

        try monitor.pollOnce(now: Date(timeIntervalSince1970: 200))

        #expect(try repository.items().isEmpty)
    }

    @Test func allowedCandidatesAreCaptured() throws {
        let allowed = ClipboardSource(bundleIdentifier: "com.example.allowed", name: "Allowed")
        let other = ClipboardSource(bundleIdentifier: "com.example.other", name: "Other")
        let pasteboard = FakePasteboardClient(snapshot: .init(text: "ordinary item", source: allowed))
        let repository = try HistoryRepository.inMemory()
        var settings = AppSettings.default
        settings.ignoredBundleIdentifiers = ["com.example.ignored"]
        let tracker = FakeSourceTracker(current: allowed, candidates: [allowed, other])
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            repository: repository,
            settings: { settings },
            sourceTracker: tracker
        )
        pasteboard.changeCount = 1

        try monitor.pollOnce(now: Date(timeIntervalSince1970: 300))

        #expect(try repository.items().count == 1)
    }

    @Test func sourceHistoryIncludesAppActiveAtWindowStartAndNewActivations() {
        let first = ClipboardSource(bundleIdentifier: "com.example.first", name: "First")
        let second = ClipboardSource(bundleIdentifier: "com.example.second", name: "Second")
        let third = ClipboardSource(bundleIdentifier: "com.example.third", name: "Third")
        var history = ClipboardSourceHistory(initialSource: first, at: Date(timeIntervalSince1970: 100))
        history.record(second, at: Date(timeIntervalSince1970: 100.2))
        history.record(third, at: Date(timeIntervalSince1970: 100.4))

        let fromMiddle = history.sources(since: Date(timeIntervalSince1970: 100.1))
        #expect(Array(fromMiddle.prefix(3)) == [first, second, third])
        let fromSecond = history.sources(since: Date(timeIntervalSince1970: 100.3))
        #expect(Set(fromSecond) == Set([second, third]))
        #expect(history.currentSource == third)
    }
}

@MainActor
private final class FakeSourceTracker: ClipboardSourceTracking {
    let currentSource: ClipboardSource
    let candidates: [ClipboardSource]

    init(current: ClipboardSource, candidates: [ClipboardSource]) {
        currentSource = current
        self.candidates = candidates
    }

    func sources(since date: Date) -> [ClipboardSource] { candidates }
}

@MainActor
private final class RecordingAccessibilityStub: AccessibilityControlling {
    let isTrusted: Bool
    init(trusted: Bool) { isTrusted = trusted }
    func requestPermission() {}
    func sendPasteCommand() -> Bool { true }
}

@MainActor
private final class FakePasteboardClient: PasteboardReading {
    var changeCount = 0
    var snapshotValue: PasteboardSnapshot

    init(snapshot: PasteboardSnapshot) {
        snapshotValue = snapshot
    }

    func snapshot() -> PasteboardSnapshot? {
        snapshotValue
    }
}

