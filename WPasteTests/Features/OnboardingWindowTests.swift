import AppKit
import Foundation
import Testing
@testable import WPaste

@MainActor
struct OnboardingWindowTests {
    private func makeController() -> (OnboardingWindowController, OnboardingStateStore) {
        let store = OnboardingStateStore(defaults: InMemoryPreferences())
        return (OnboardingWindowController(stateStore: store), store)
    }

    @Test func closingOnboardingWindowAcknowledgesState() {
        let (controller, store) = makeController()
        #expect(store.isRequired)

        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))

        #expect(!store.isRequired)
    }

    @Test func closingRealOnboardingWindowWithRedButtonDoesNotCrash() throws {
        let (controller, store) = makeController()
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        controller.showIfNeeded()
        defer {
            for window in NSApp.windows where !before.contains(ObjectIdentifier(window)) {
                window.orderOut(nil)
                window.close()
            }
        }
        let window = try #require(NSApp.windows.first {
            !before.contains(ObjectIdentifier($0)) && $0.title == "欢迎使用 WPaste"
        })
        #expect(window.isReleasedWhenClosed == false)

        window.performClose(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        #expect(!store.isRequired)
        #expect(!window.isVisible)
    }

    @Test func clickingStartUsingOnRealOnboardingWindowDoesNotCrash() throws {
        let (controller, store) = makeController()
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        controller.showIfNeeded()
        defer {
            for window in NSApp.windows where !before.contains(ObjectIdentifier(window)) {
                window.orderOut(nil)
                window.close()
            }
        }
        let window = try #require(NSApp.windows.first {
            !before.contains(ObjectIdentifier($0)) && $0.title == "欢迎使用 WPaste"
        })
        window.contentView?.layoutSubtreeIfNeeded()

        controller.continueFromOnboarding()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        #expect(!store.isRequired)
        #expect(!window.isVisible)
    }
}
