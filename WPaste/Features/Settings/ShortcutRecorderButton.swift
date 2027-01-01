import AppKit
import SwiftUI

/// Converts a physical key event into a shortcut. Uses hardware keyCode rather
/// than `characters`, so Option/Shift-modified chords (⌥V → √, ⇧2 → @) still
/// map to the intended physical key and display name.
enum ShortcutRecorderMapping {
    static func shortcut(forKeyCode keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> Shortcut? {
        let modifiers = ShortcutModifiers(modifierFlags)
        guard !modifiers.isEmpty else { return nil }
        guard !Shortcut.isModifierKeyCode(UInt32(keyCode)) else { return nil }
        return Shortcut(keyCode: UInt32(keyCode), modifiers: modifiers)
    }
}

struct ShortcutRecorderButton: View {
    let current: String
    let onRecorded: (Shortcut) -> Void
    @State private var isRecording = false
    @State private var eventMonitor: Any?

    var body: some View {
        Button(isRecording ? "请按快捷键…" : current) {
            startRecording()
        }
        .font(.body.monospaced())
        .buttonStyle(.bordered)
        .accessibilityLabel(isRecording ? "正在录制快捷键" : "当前快捷键 \(current)")
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            guard let shortcut = ShortcutRecorderMapping.shortcut(
                forKeyCode: event.keyCode,
                modifierFlags: event.modifierFlags
            ) else {
                // Consume modifier-less or modifier-only keys while recording so
                // they do not accidentally trigger other app actions.
                return nil
            }
            stopRecording()
            onRecorded(shortcut)
            return nil
        }
    }

    private func stopRecording() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        isRecording = false
    }
}
