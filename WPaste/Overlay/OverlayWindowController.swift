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
    #if DEBUG
    var panelForTesting: NSWindow? { panel }
    var toastWindowForTesting: NSWindow? { toastPanel }
    var isModalPresentationActive: Bool { isPresentingModal }
    #endif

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
        let maxLabelWidth = max(1, maxWidth - horizontalPadding * 2)
        let probe = makeToastLabel(message: message)
        // Measure with the real NSTextField cell so internal padding and line
        // fragment padding are included. Raw NSString boundingRect excludes
        // them, which caused short messages to wrap into a clipped second line.
        let ideal = probe.sizeThatFits(NSSize(width: 10_000, height: 10_000))
        let idealWidth = ceil(ideal.width)
        let wraps = idealWidth > maxLabelWidth
        // Add a point of slack around the measured ideal width because cell
        // padding can round differently once the final label width is applied.
        let contentWidth = wraps ? maxLabelWidth : max(1, idealWidth + 1)
        let width = wraps ? maxWidth : min(maxWidth, max(120, contentWidth + horizontalPadding * 2))
        let finalLabelWidth = max(1, width - horizontalPadding * 2)
        probe.preferredMaxLayoutWidth = finalLabelWidth
        let finalHeight = ceil(probe.sizeThatFits(NSSize(width: finalLabelWidth, height: 10_000)).height)
        let height = max(40, finalHeight + verticalPadding * 2 + 2)
        return ToastLayout(
            size: NSSize(width: width, height: height),
            textSize: NSSize(width: finalLabelWidth, height: finalHeight)
        )
    }

    private static func makeToastLabel(message: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.alignment = .center
        label.textColor = .labelColor
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.isSelectable = false
        label.drawsBackground = false
        label.isBezeled = false
        return label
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

        let label = makeToastLabel(message: message)
        let labelWidth = max(1, size.width - horizontalPadding * 2)
        // Keep the field's preferred wrap width aligned with the window's
        // maximum content width so Auto Layout/intrinsic measurements agree
        // with the manually laid out frame.
        label.preferredMaxLayoutWidth = labelWidth
        label.frame = NSRect(
            x: horizontalPadding,
            y: verticalPadding,
            width: labelWidth,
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
