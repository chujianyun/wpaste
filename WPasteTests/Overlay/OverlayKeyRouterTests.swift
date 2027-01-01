import Foundation
import SwiftUI
import Testing
@testable import WPaste

struct OverlayKeyRouterTests {
    private let defaults = ShortcutManager.defaultShortcuts

    @Test func defaultArrowsReturnAndEscapeMapToNavigationCommands() {
        let router = OverlayKeyRouter(shortcuts: defaults)
        #expect(router.command(forKeyCode: 123, modifiers: []) == .movePrevious)
        #expect(router.command(forKeyCode: 124, modifiers: []) == .moveNext)
        #expect(router.command(forKeyCode: 36, modifiers: []) == .paste)
        #expect(router.command(forKeyCode: 76, modifiers: []) == .paste)
        #expect(router.command(forKeyCode: 53, modifiers: []) == .close)
        #expect(router.command(forKeyCode: 0, modifiers: []) == nil)
    }

    @Test func defaultQuickPasteMatchesCommandPlusDigitsOneThroughNine() {
        let router = OverlayKeyRouter(shortcuts: defaults)
        #expect(router.command(forKeyCode: 18, modifiers: [.command]) == .quickPaste(1))
        #expect(router.command(forKeyCode: 19, modifiers: [.command]) == .quickPaste(2))
        #expect(router.command(forKeyCode: 25, modifiers: [.command]) == .quickPaste(9))
        #expect(router.command(forKeyCode: 29, modifiers: [.command]) == nil)
        #expect(router.command(forKeyCode: 18, modifiers: [.command, .shift]) == nil)
    }

    @Test func defaultPinboardAndPlainTextShortcutsMapToCommands() {
        let router = OverlayKeyRouter(shortcuts: defaults)
        #expect(router.command(forKeyCode: 124, modifiers: [.command]) == .nextPinboard)
        #expect(router.command(forKeyCode: 123, modifiers: [.command]) == .previousPinboard)
        #expect(router.command(forKeyCode: 9, modifiers: [.command, .option]) == .togglePlainText)
    }

    @Test func customizedShortcutsAreHonored() {
        var shortcuts = defaults
        shortcuts[.nextPinboard] = Shortcut(keyCode: 45, modifiers: [.option, .command])
        shortcuts[.previousPinboard] = Shortcut(keyCode: 46, modifiers: [.option, .command])
        shortcuts[.quickPaste] = Shortcut(keyCode: 19, modifiers: [.option])
        shortcuts[.plainTextMode] = Shortcut(keyCode: 17, modifiers: [.control, .option])
        let router = OverlayKeyRouter(shortcuts: shortcuts)

        #expect(router.command(forKeyCode: 45, modifiers: [.command, .option]) == .nextPinboard)
        #expect(router.command(forKeyCode: 46, modifiers: [.command, .option]) == .previousPinboard)
        #expect(router.command(forKeyCode: 124, modifiers: [.command]) == nil)
        #expect(router.command(forKeyCode: 18, modifiers: [.command]) == nil)
        #expect(router.command(forKeyCode: 26, modifiers: [.option]) == .quickPaste(7))
        #expect(router.command(forKeyCode: 17, modifiers: [.control, .option]) == .togglePlainText)
    }

    @Test func shortcutKeyMapDisplaysReadableNamesAndKeyEquivalents() {
        #expect(ShortcutKeyMap.displayName(for: 0) == "A")
        #expect(ShortcutKeyMap.displayName(for: 8) == "C")
        #expect(ShortcutKeyMap.displayName(for: 9) == "V")
        #expect(ShortcutKeyMap.displayName(for: 35) == "P")
        #expect(ShortcutKeyMap.displayName(for: 123) == "←")
        #expect(ShortcutKeyMap.displayName(for: 18) == "1")
        #expect(ShortcutKeyMap.keyEquivalent(for: 8) == KeyEquivalent("c"))
        #expect(ShortcutKeyMap.keyEquivalent(for: 123) == .leftArrow)
        #expect(ShortcutKeyMap.keyEquivalent(for: 999) == nil)
    }
}
