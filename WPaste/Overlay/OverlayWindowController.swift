import AppKit
import SwiftUI

enum OverlayPlacement {
    static func frame(in visibleFrame: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: visibleFrame.minX, y: visibleFrame.minY, width: visibleFrame.width, height: min(height, visibleFrame.height))
    }
}

struct ToastLayout: Equatable {
    let size: NSSize
    let textSize: NSSize
}

@MainActor
final class OverlayWindowController: NSObject, NSWindowDelegate {
    private var panel: KeyablePanel?
    private var toastPanel: NSPanel?
    private var toastDismissTask: Task<Void, Never>?
    private var isPresentingModal = false

    var isVisible: Bool { panel?.isVisible == true }
    var hasVisibleToast: Bool { toastPanel?.isVisible == true }
    var panelForTesting: NSWindow? { panel }
    var toastWindowForTesting: NSWindow? { toastPanel }
    var isModalPresentationActive: Bool { isPresentingModal }

    func show<Content: View>(hideFromScreenCapture: Bool = false, @ViewBuilder content: () -> Content) {
        let screen = screenAtMouse() ?? NSScreen.main
        guard let screen else { return }
        let panel = panel ?? makePanel()
        isPresentingModal = false
        panel.level = .floating
        panel.sharingType = hideFromScreenCapture ? .none : .readOnly
        panel.contentViewController = NSHostingController(rootView: content())
        panel.setFrame(OverlayPlacement.frame(in: screen.visibleFrame, height: 332), display: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.panel = panel
    }

    func hide() {
        isPresentingModal = false
        panel?.level = .floating
        panel?.orderOut(nil)
    }

    /// Alerts presented from the panel (Pinboard create/rename) become key
    /// windows of their own. Keep the overlay visible behind them, lower its
    /// floating level so the alert is not covered, and restore the floating
    /// panel when the alert closes.
    func setModalPresented(_ presented: Bool) {
        isPresentingModal = presented
        guard let panel else { return }
        if presented {
            panel.level = .normal
            panel.orderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            panel.level = .floating
            if panel.isVisible {
                panel.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    /// Non-activating HUD shown above any app so paste fallbacks and failures
    /// remain visible after the history panel closes, without stealing key
    /// focus from the target application during automatic paste.
    func showToast(_ message: String, duration: Duration = .seconds(2.4)) {
        toastDismissTask?.cancel()
        let toast = toastPanel ?? makeToastPanel()
        let screen = screenAtMouse() ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? .zero
        let maxWidth = min(760, max(240, visibleFrame.width - 96))
        let layout = Self.toastLayout(for: message, maxWidth: maxWidth)
        let size = NSSize(
            width: layout.size.width,
            height: min(layout.size.height, max(80, visibleFrame.height - 200))
        )
        let yOffset: CGFloat = isVisible ? 348 : 72
        let origin = NSPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.minY + yOffset
        )
        // Size the window before installing the content view. The panel is
        // created with a zero rect; assigning a content view while it is still
        // zero-sized can distort autoresizing subview frames and clip text.
        toast.setFrame(NSRect(origin: origin, size: size), display: false)
        let content = Self.makeToastContentView(message: message, size: size)
        toast.contentView = content
        content.frame = NSRect(origin: .zero, size: size)
        toast.displayIfNeeded()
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
        guard !isPresentingModal else { return }
        if (notification.object as? NSWindow) === panel {
            hide()
        }
    }

    static func toastLayout(for message: String, maxWidth: CGFloat) -> ToastLayout {
        let horizontalPadding: CGFloat = 22
        let verticalPadding: CGFloat = 12
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let maxTextWidth = max(80, maxWidth - horizontalPadding * 2)
        let singleLine = (message as NSString).boundingRect(
            with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        let singleWidth = ceil(singleLine.width)
        let wraps = singleWidth > maxTextWidth
        let textWidth = wraps ? maxTextWidth : max(1, singleWidth + 2)
        let bounded = (message as NSString).boundingRect(
            with: NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        // When text wraps, keep the full allowed width instead of shrinking to
        // the measured longest line; otherwise the final label width can be
        // narrower than the width used to measure height and the last line is
        // clipped.
        let width = wraps ? maxWidth : min(maxWidth, max(120, ceil(bounded.width) + horizontalPadding * 2))
        let height = max(40, ceil(bounded.height) + verticalPadding * 2 + 2)
        return ToastLayout(
            size: NSSize(width: width, height: height),
            textSize: NSSize(width: textWidth, height: ceil(bounded.height))
        )
    }

    private static func makeToastContentView(message: String, size: NSSize) -> NSView {
        let horizontalPadding: CGFloat = 22
        let verticalPadding: CGFloat = 12
        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        container.material = .popover
        container.blendingMode = .behindWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = min(16, size.height / 2)
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        container.setAccessibilityIdentifier("app-toast")

        let label = NSTextField(wrappingLabelWithString: message)
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.alignment = .center
        label.textColor = .labelColor
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.isSelectable = false
        label.drawsBackground = false
        label.isBezeled = false
        label.frame = NSRect(
            x: horizontalPadding,
            y: verticalPadding,
            width: max(1, size.width - horizontalPadding * 2),
            height: max(1, size.height - verticalPadding * 2)
        )
        label.autoresizingMask = [.width, .height]
        label.setAccessibilityIdentifier("app-toast-text")
        container.addSubview(label)
        return container
    }

    private func makePanel() -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.isReleasedWhenClosed = false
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
        panel.isReleasedWhenClosed = false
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
