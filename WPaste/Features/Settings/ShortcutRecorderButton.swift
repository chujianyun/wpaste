import SwiftUI

struct ShortcutRecorderButton: View {
    let current: String
    let onRecorded: (Shortcut) -> Void
    @State private var isRecording = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(isRecording ? "请按快捷键…" : current) {
            isRecording = true
            isFocused = true
        }
        .font(.body.monospaced())
        .buttonStyle(.bordered)
        .focused($isFocused)
        .onKeyPress(phases: .down) { press in
            guard isRecording else { return .ignored }
            if press.key == .escape {
                isRecording = false
                return .handled
            }
            guard let keyCode = ShortcutKeyMap.keyCode(for: press), !press.modifiers.isEmpty else {
                return .handled
            }
            onRecorded(Shortcut(keyCode: keyCode, modifiers: ShortcutModifiers(press.modifiers)))
            isRecording = false
            return .handled
        }
        .accessibilityLabel(isRecording ? "正在录制快捷键" : "当前快捷键 \(current)")
    }
}

private extension ShortcutKeyMap {
    static func keyCode(for press: KeyPress) -> UInt32? {
        if press.key == .leftArrow { return 123 }
        if press.key == .rightArrow { return 124 }
        let character = press.characters.lowercased()
        return keyCodes[character]
    }
}
