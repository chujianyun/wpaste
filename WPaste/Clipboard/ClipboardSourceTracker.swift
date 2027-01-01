import AppKit
import Foundation

@MainActor
protocol ClipboardSourceTracking: AnyObject {
    var currentSource: ClipboardSource { get }
    func sources(since date: Date) -> [ClipboardSource]
}

/// Pure, testable record of application activations used to conservatively
/// evaluate which apps may have written the clipboard during a polling window.
struct ClipboardSourceHistory: Equatable {
    struct Activation: Equatable {
        let source: ClipboardSource
        let date: Date
    }

    private(set) var activations: [Activation]
    private let maxEntries: Int

    init(initialSource: ClipboardSource, at date: Date, maxEntries: Int = 64) {
        self.activations = [Activation(source: initialSource, date: date)]
        self.maxEntries = maxEntries
    }

    var currentSource: ClipboardSource {
        activations.last?.source ?? .init(bundleIdentifier: nil, name: "未知应用")
    }

    mutating func record(_ source: ClipboardSource, at date: Date) {
        if let last = activations.last,
           last.source.bundleIdentifier == source.bundleIdentifier,
           last.source.name == source.name {
            activations[activations.count - 1] = Activation(source: source, date: date)
        } else {
            activations.append(Activation(source: source, date: date))
        }
        if activations.count > maxEntries {
            activations.removeFirst(activations.count - maxEntries)
        }
    }

    /// Returns every source that may have been frontmost since `date`:
    /// the app active at `date`, every app activated afterwards, and the
    /// current frontmost app. Used to make ignore-app filtering conservative.
    func sources(since date: Date) -> [ClipboardSource] {
        var result: [ClipboardSource] = []
        if let baseline = activations.last(where: { $0.date <= date }) {
            result.append(baseline.source)
        } else if let earliest = activations.first {
            result.append(earliest.source)
        }
        for activation in activations where activation.date > date {
            result.append(activation.source)
        }
        result.append(currentSource)

        var seen: Set<String> = []
        return result.filter { source in
            let key = "\(source.bundleIdentifier ?? "")\u{0}\(source.name)"
            return seen.insert(key).inserted
        }
    }
}

@MainActor
final class WorkspaceClipboardSourceTracker: ClipboardSourceTracking {
    private let workspace: NSWorkspace
    private let notificationCenter: NotificationCenter
    private let now: () -> Date
    private var history: ClipboardSourceHistory
    private var observer: NSObjectProtocol?

    init(
        workspace: NSWorkspace = .shared,
        notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        now: @escaping () -> Date = Date.init
    ) {
        self.workspace = workspace
        self.notificationCenter = notificationCenter
        self.now = now
        let initial = Self.source(for: workspace.frontmostApplication)
        self.history = ClipboardSourceHistory(initialSource: initial, at: now())
        observer = notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.history.record(Self.source(for: application), at: self.now())
            }
        }
    }

    var currentSource: ClipboardSource { history.currentSource }

    func sources(since date: Date) -> [ClipboardSource] {
        history.sources(since: date)
    }

    private static func source(for application: NSRunningApplication?) -> ClipboardSource {
        ClipboardSource(
            bundleIdentifier: application?.bundleIdentifier,
            name: application?.localizedName ?? "未知应用"
        )
    }
}
