import AppKit

@MainActor
protocol ApplicationTargeting: AnyObject {
    var isRunning: Bool { get }
    func activate() -> Bool
    func activateAndWait(timeout: TimeInterval) -> Bool
}

extension ApplicationTargeting {
    /// Test doubles that do not model activation timing use the immediate result.
    func activateAndWait(timeout: TimeInterval) -> Bool { activate() }
}

@MainActor
final class RunningApplicationTarget: ApplicationTargeting {
    // The workspace can release its wrapper after the history panel takes focus.
    // Retain it until pasting finishes; isTerminated still tracks a real app exit.
    private let application: NSRunningApplication

    init(application: NSRunningApplication) {
        self.application = application
    }

    var isRunning: Bool { !application.isTerminated }

    func activate() -> Bool {
        application.activate(options: [.activateAllWindows])
    }

    func activateAndWait(timeout: TimeInterval = 0.8) -> Bool {
        guard !application.isTerminated else { return false }
        if isFrontmost { return true }
        guard application.activate(options: [.activateAllWindows]) else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if application.isTerminated { return false }
            if isFrontmost { return true }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return !application.isTerminated && isFrontmost
    }

    private var isFrontmost: Bool {
        application.isActive
            || NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier
    }
}

@MainActor
struct FrontmostApplicationClient {
    func capture() -> ApplicationTargeting? {
        guard let application = NSWorkspace.shared.frontmostApplication else { return nil }
        return RunningApplicationTarget(application: application)
    }
}
