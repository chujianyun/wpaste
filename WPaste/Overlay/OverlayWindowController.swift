import AppKit
import SwiftUI

enum OverlayPlacement {
    static func frame(in visibleFrame: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: visibleFrame.minX, y: visibleFrame.minY, width: visibleFrame.width, height: min(height, visibleFrame.height))
    }
}

@MainActor
final class OverlayWindowController: NSObject, NSWindowDelegate {
    private var panel: KeyablePanel?
    private var toastPanel: NSPanel?
    private var toastDismissTask: Task<Void, Never>?

    var isVisible: Bool { panel?.isVisible == true }
    var hasVisibleToast: Bool { toastPanel?.isVisible == true }

    func show<Content: View>(hideFromScreenCapture: Bool = false, @ViewBuilder content: () -> Content) {
        let screen = screenAtMouse() ?? NSScreen.main
        guard let screen else { return }
        let panel = panel ?? makePanel()
        panel.sharingType = hideFromScreenCapture ? .none : .readOnly
        panel.contentViewController = NSHostingController(rootView: content())
        panel.setFrame(OverlayPlacement.frame(in: screen.visibleFrame, height: 332), display: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
    }

    /// Non-activating HUD shown above any app so paste fallbacks and failures
    /// remain visible after the history panel closes, without stealing key
    /// focus from the target application during automatic paste.
    func showToast(_ message: String, duration: Duration = .seconds(2.4)) {
        toastDismissTask?.cancel()
        let toast = toastPanel ?? makeToastPanel()
        toast.contentViewController = NSHostingController(rootView: ToastContentView(message: message))
        let screen = screenAtMouse() ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? .zero
        let size = NSSize(width: min(560, max(240, visibleFrame.width - 48)), height: 56)
        let yOffset: CGFloat = isVisible ? 348 : 72
        let origin = NSPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.minY + yOffset
        )
        toast.setFrame(NSRect(origin: origin, size: size), display: true)
        toast.orderFrontRegardless()
        toastPanel = toast
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.hideToast()
        }
    }

    func hideToast() {
        toastDismissTask?.cancel()
        toastDismissTask = nil
        toastPanel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === panel {
            hide()
        }
    }

    private func makePanel() -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        return panel
    }

    private func makeToastPanel() -> NSPanel {
        let panel = ToastPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return panel
    }

    private func screenAtMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) }
    }
}

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class ToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct ToastContentView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.callout.weight(.medium))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
            .padding(4)
            .accessibilityIdentifier("app-toast")
    }
}
