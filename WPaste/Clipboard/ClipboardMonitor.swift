import Foundation

@MainActor
final class ClipboardMonitor {
    private let pasteboard: PasteboardReading
    private let repository: HistoryRepository
    private let settings: () -> AppSettings
    private let parser: ClipboardParser
    private let privacyFilter: PrivacyFilter
    private let sourceTracker: ClipboardSourceTracking?
    private let errorHandler: ((Error) -> Void)?
    private let persist: ((ParsedClipboard, String, Date) throws -> Void)?
    private let nowProvider: () -> Date
    private var lastChangeCount: Int
    private var lastPollDate: Date
    private var pollingTask: Task<Void, Never>?
    private var suppression: (fingerprints: Set<String>, until: Date)?
    private var lastErrorReportedAt: Date?

    init(
        pasteboard: PasteboardReading,
        repository: HistoryRepository,
        settings: @escaping () -> AppSettings,
        parser: ClipboardParser = .init(),
        privacyFilter: PrivacyFilter = .init(),
        sourceTracker: ClipboardSourceTracking? = nil,
        errorHandler: ((Error) -> Void)? = nil,
        persist: ((ParsedClipboard, String, Date) throws -> Void)? = nil,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.pasteboard = pasteboard
        self.repository = repository
        self.settings = settings
        self.parser = parser
        self.privacyFilter = privacyFilter
        self.sourceTracker = sourceTracker
        self.errorHandler = errorHandler
        self.persist = persist
        self.nowProvider = nowProvider
        lastChangeCount = pasteboard.changeCount
        lastPollDate = nowProvider()
    }

    func start(interval: Duration = .milliseconds(500)) {
        guard pollingTask == nil else { return }
        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try self?.pollOnce()
                } catch {
                    // The monitor intentionally keeps lastChangeCount unchanged
                    // after persistence failures so the next poll retries.
                }
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func suppressNextWrite(fingerprints: Set<String>, until: Date) {
        suppression = (fingerprints, until)
    }

    func suppressNextWrite(fingerprint: String, until: Date) {
        suppressNextWrite(fingerprints: [fingerprint], until: until)
    }

    func pollOnce(now: Date = .now) throws {
        let currentChangeCount = pasteboard.changeCount
        let windowStart = lastPollDate
        lastPollDate = now
        guard currentChangeCount != lastChangeCount else { return }
        guard let snapshot = pasteboard.snapshot(),
              // Restored images also expose a file URL and may have been transcoded to PNG;
              // their parsed fingerprint no longer necessarily matches the original image.
              !snapshot.declaredTypes.contains(PasteboardSnapshot.restoredImageType),
              let parsed = parser.parse(snapshot) else {
            lastChangeCount = currentChangeCount
            return
        }

        let currentSettings = settings()
        var sources = [parsed.source]
        if let sourceTracker {
            sources.append(contentsOf: sourceTracker.sources(since: windowStart))
        }
        for source in uniqueSources(sources) {
            let candidate = ParsedClipboard(
                payload: parsed.payload,
                source: source,
                declaredTypes: parsed.declaredTypes,
                imageData: parsed.imageData
            )
            guard privacyFilter.decision(for: candidate, settings: currentSettings) == .allow else {
                lastChangeCount = currentChangeCount
                return
            }
        }

        let fingerprint = parsed.imageData.map(ContentFingerprint.make(forImageData:))
            ?? ContentFingerprint.make(for: parsed.payload)
        if let suppression, suppression.until >= now, suppression.fingerprints.contains(fingerprint) {
            self.suppression = nil
            lastChangeCount = currentChangeCount
            lastErrorReportedAt = nil
            return
        }
        if let suppression, suppression.until < now {
            self.suppression = nil
        }

        do {
            if let persist {
                try persist(parsed, fingerprint, now)
            } else {
                try repository.upsert(candidate: parsed, fingerprint: fingerprint, at: now)
            }
            lastChangeCount = currentChangeCount
            lastErrorReportedAt = nil
        } catch {
            // Leave lastChangeCount untouched so the next poll retries the
            // same clipboard content. Report at most once every 5 seconds.
            if lastErrorReportedAt == nil || now.timeIntervalSince(lastErrorReportedAt!) >= 5 {
                lastErrorReportedAt = now
                errorHandler?(error)
            }
            throw error
        }
    }

    private func uniqueSources(_ sources: [ClipboardSource]) -> [ClipboardSource] {
        var seen: Set<String> = []
        return sources.filter { source in
            let key = "\(source.bundleIdentifier ?? "")\u{0}\(source.name)"
            return seen.insert(key).inserted
        }
    }
}
