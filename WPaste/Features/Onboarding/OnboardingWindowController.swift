import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let stateStore: OnboardingStateStore
    private var window: NSWindow?

    init(stateStore: OnboardingStateStore = .init()) {
        self.stateStore = stateStore
    }

    func showIfNeeded() {
        guard stateStore.isRequired, window == nil else { return }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // The controller owns the window strongly. AppKit must not also release
        // it on close, otherwise closing the onboarding window over-releases it.
        window.isReleasedWhenClosed = false
        window.title = "欢迎使用 WPaste"
        window.center()
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: OnboardingView { [weak self] in
            self?.continueFromOnboarding()
        })
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }

    /// Shared by the "开始使用" button and tests: acknowledges first-run state
    /// and closes the retained onboarding window.
    func continueFromOnboarding() {
        stateStore.acknowledge()
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        // Dismissing the onboarding window with the close button counts as
        // acknowledgement so it does not reappear on every launch.
        stateStore.acknowledge()
        window = nil
    }
}
