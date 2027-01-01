import AppKit
import Foundation
import Testing
@testable import WPaste

@MainActor
struct OnboardingWindowTests {
    @Test func closingOnboardingWindowAcknowledgesState() {
        let store = OnboardingStateStore(defaults: InMemoryPreferences())
        #expect(store.isRequired)
        let controller = OnboardingWindowController(stateStore: store)

        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))

        #expect(!store.isRequired)
    }
}
