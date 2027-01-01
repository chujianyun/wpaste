import AppKit
import SwiftUI
import Testing
@testable import WPaste

@MainActor
struct OverlayWindowControllerTests {
    @Test func modalPresentationLowersOverlayLevelAndSurvivesResignKey() throws {
        let controller = OverlayWindowController()
        controller.show { Text("Overlay") }
        defer { controller.hide() }
        let panel = try #require(controller.panelForTesting)
        #expect(panel.isReleasedWhenClosed == false)
        #expect(panel.level == .floating)

        controller.setModalPresented(true)

        #expect(controller.isModalPresentationActive)
        #expect(panel.level == .normal)
        #expect(controller.isVisible)
        // Alert becomes key while overlay stays visible behind it.
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        #expect(controller.isVisible)

        controller.setModalPresented(false)

        #expect(!controller.isModalPresentationActive)
        #expect(panel.level == .floating)
        #expect(controller.isVisible)
    }

    @Test func closingOverlayWindowDirectlyDoesNotOverRelease() throws {
        let controller = OverlayWindowController()
        controller.show { Text("Overlay") }
        let panel = try #require(controller.panelForTesting)
        #expect(panel.isReleasedWhenClosed == false)
        panel.close()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        controller.hide()
    }
}
