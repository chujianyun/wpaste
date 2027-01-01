import AppKit
import Foundation
import SwiftUI

struct ShortcutModifiers: Codable, OptionSet, Hashable, Sendable {
    let rawValue: UInt32

    static let command = ShortcutModifiers(rawValue: 1 << 0)
    static let option = ShortcutModifiers(rawValue: 1 << 1)
    static let control = ShortcutModifiers(rawValue: 1 << 2)
    static let shift = ShortcutModifiers(rawValue: 1 << 3)

    init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    init(_ flags: NSEvent.ModifierFlags) {
        var result: ShortcutModifiers = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.shift) { result.insert(.shift) }
        self = result
    }

    init(_ modifiers: EventModifiers) {
        var result: ShortcutModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.control) { result.insert(.control) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        self = result
    }

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if contains(.command) { result.insert(.command) }
        if contains(.option) { result.insert(.option) }
        if contains(.control) { result.insert(.control) }
        if contains(.shift) { result.insert(.shift) }
        return result
    }
}

struct Shortcut: Codable, Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: ShortcutModifiers

    var keyEquivalent: KeyEquivalent? {
        ShortcutKeyMap.keyEquivalent(for: keyCode)
    }

    var eventModifiers: EventModifiers { modifiers.eventModifiers }

    static func isModifierKeyCode(_ keyCode: UInt32) -> Bool {
        [55, 56, 57, 58, 59, 60, 61, 62, 63].contains(keyCode)
    }

    var isModifierOnly: Bool {
        Self.isModifierKeyCode(keyCode)
    }
}

enum ShortcutAction: String, CaseIterable, Codable, Hashable, Sendable {
    case showHistory
    case nextPinboard
    case previousPinboard
    case quickPaste
    case plainTextMode
}

enum ShortcutUpdateResult: Equatable {
    case success
    case internalConflict(ShortcutAction)
    case registrationFailed
    case invalidShortcut
}

/// US hardware key mapping shared by the recorder, display formatting, overlay
/// key routing, and dynamic menu shortcuts.
enum ShortcutKeyMap {
    static let keyCodes: [String: UInt32] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
        "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22,
        "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37,
        "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50
    ]

    private static let displayByKeyCode: [UInt32: String] = {
        var map: [UInt32: String] = [:]
        for (character, code) in keyCodes {
            let display = character == "\\" ? "\\" : character.uppercased()
            map[code] = display
        }
        return map
    }()

    private static let digitsByKeyCode: [UInt32: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 29: 0
    ]

    static func digitValue(for keyCode: UInt32) -> Int? {
        guard let digit = digitsByKeyCode[keyCode], digit >= 1 else { return nil }
        return digit
    }

    static func displayName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 36: return "↩"
        case 48: return "⇥"
        case 49: return "Space"
        case 51: return "⌫"
        case 53: return "⎋"
        case 76: return "⌤"
        case 117: return "⌦"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default: return displayByKeyCode[keyCode] ?? "Key\(keyCode)"
        }
    }

    static func keyEquivalent(for keyCode: UInt32) -> KeyEquivalent? {
        switch keyCode {
        case 36, 76: return .return
        case 48: return .tab
        case 49: return .space
        case 51, 117: return .delete
        case 53: return .escape
        case 123: return .leftArrow
        case 124: return .rightArrow
        case 125: return .downArrow
        case 126: return .upArrow
        default:
            guard let display = displayByKeyCode[keyCode], display.count == 1, let character = display.lowercased().first else {
                return nil
            }
            return KeyEquivalent(character)
        }
    }
}

extension Shortcut {
    var menuKeyEquivalent: KeyEquivalent? { keyEquivalent }
}
