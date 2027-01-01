import Foundation

enum OverlayKeyCommand: Equatable, Sendable {
    case movePrevious
    case moveNext
    case paste
    case close
    case togglePlainText
    case quickPaste(Int)
    case nextPinboard
    case previousPinboard
}

/// Maps raw key events to overlay actions using the user's configurable
/// shortcuts plus the fixed arrow/Return/Escape navigation keys.
struct OverlayKeyRouter: Sendable {
    let shortcuts: [ShortcutAction: Shortcut]

    init(shortcuts: [ShortcutAction: Shortcut]) {
        self.shortcuts = shortcuts
    }

    func command(forKeyCode keyCode: UInt32, modifiers: ShortcutModifiers) -> OverlayKeyCommand? {
        if matches(.nextPinboard, keyCode: keyCode, modifiers: modifiers) { return .nextPinboard }
        if matches(.previousPinboard, keyCode: keyCode, modifiers: modifiers) { return .previousPinboard }
        if matches(.plainTextMode, keyCode: keyCode, modifiers: modifiers) { return .togglePlainText }

        if let quickPaste = shortcuts[.quickPaste], quickPaste.modifiers == modifiers {
            if let position = ShortcutKeyMap.digitValue(for: keyCode) {
                return .quickPaste(position)
            }
            if quickPaste.keyCode == keyCode {
                return .quickPaste(1)
            }
        }

        guard modifiers.isEmpty else { return nil }
        switch keyCode {
        case 123: return .movePrevious
        case 124: return .moveNext
        case 36, 76: return .paste
        case 53: return .close
        default: return nil
        }
    }

    private func matches(_ action: ShortcutAction, keyCode: UInt32, modifiers: ShortcutModifiers) -> Bool {
        guard let shortcut = shortcuts[action] else { return false }
        return shortcut.keyCode == keyCode && shortcut.modifiers == modifiers
    }
}
