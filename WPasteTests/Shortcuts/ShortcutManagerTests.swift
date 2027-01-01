import Testing
@testable import WPaste

@MainActor
struct ShortcutManagerTests {
    @Test func availableActionsExcludeRemovedPasteStack() {
        #expect(ShortcutAction.allCases == [
            .showHistory,
            .nextPinboard,
            .previousPinboard,
            .quickPaste,
            .plainTextMode
        ])
    }

    @Test func rejectsDuplicateChordWithoutChangingExistingShortcut() {
        let registrar = FakeShortcutRegistrar()
        let manager = ShortcutManager(registrar: registrar)
        let original = manager.shortcuts[.showHistory]

        let result = manager.update(.showHistory, to: manager.shortcuts[.nextPinboard]!)

        #expect(result == .internalConflict(.nextPinboard))
        #expect(manager.shortcuts[.showHistory] == original)
    }

    @Test func failedSystemRegistrationKeepsOldShortcutRegistered() {
        let registrar = FakeShortcutRegistrar()
        let manager = ShortcutManager(registrar: registrar)
        let original = manager.shortcuts[.showHistory]!
        let replacement = Shortcut(keyCode: 8, modifiers: [.command, .option])
        registrar.rejected = replacement

        let result = manager.update(.showHistory, to: replacement)

        #expect(result == .registrationFailed)
        #expect(manager.shortcuts[.showHistory] == original)
        #expect(registrar.registered.contains(original))
    }

    @Test func resetRestoresDefaultShortcuts() {
        let registrar = FakeShortcutRegistrar()
        let manager = ShortcutManager(registrar: registrar)
        _ = manager.update(.showHistory, to: .init(keyCode: 9, modifiers: [.command, .option]))
        manager.resetDefaults()
        #expect(manager.shortcuts == ShortcutManager.defaultShortcuts)
    }

    @Test func recordingTheSameShortcutAgainSucceedsWithoutDuplicateRegistration() {
        let registrar = FakeShortcutRegistrar()
        let manager = ShortcutManager(registrar: registrar)
        let current = manager.shortcuts[.showHistory]!

        let result = manager.update(.showHistory, to: current)

        #expect(result == .success)
        #expect(manager.shortcuts[.showHistory] == current)
        #expect(registrar.registered == [current])
        #expect(registrar.unregistered.isEmpty)
    }

    @Test func recordingSameLocalShortcutAgainSucceeds() {
        let manager = ShortcutManager(registrar: FakeShortcutRegistrar())
        let current = manager.shortcuts[.plainTextMode]!

        #expect(manager.update(.plainTextMode, to: current) == .success)
        #expect(manager.shortcuts[.plainTextMode] == current)
    }

    @Test func physicalKeyCodeMappingSupportsOptionAndShiftChords() {
        let optionV = ShortcutRecorderMapping.shortcut(forKeyCode: 9, modifierFlags: [.option])
        #expect(optionV == Shortcut(keyCode: 9, modifiers: [.option]))
        #expect(ShortcutKeyMap.displayName(for: 9) == "V")

        let shiftTwo = ShortcutRecorderMapping.shortcut(forKeyCode: 19, modifierFlags: [.shift])
        #expect(shiftTwo == Shortcut(keyCode: 19, modifiers: [.shift]))

        let optionShiftTwo = ShortcutRecorderMapping.shortcut(forKeyCode: 19, modifierFlags: [.option, .shift])
        #expect(optionShiftTwo?.modifiers.contains(.option) == true)
        #expect(optionShiftTwo?.modifiers.contains(.shift) == true)

        #expect(ShortcutRecorderMapping.shortcut(forKeyCode: 9, modifierFlags: []) == nil)
        #expect(ShortcutRecorderMapping.shortcut(forKeyCode: 56, modifierFlags: [.shift]) == nil)
    }
}

@MainActor
private final class FakeShortcutRegistrar: ShortcutRegistering {
    var registered: Set<Shortcut> = []
    var unregistered: [Shortcut] = []
    var rejected: Shortcut?

    func register(_ shortcut: Shortcut, action: ShortcutAction) -> Bool {
        guard shortcut != rejected else { return false }
        registered.insert(shortcut)
        return true
    }

    func unregister(_ shortcut: Shortcut) {
        unregistered.append(shortcut)
        registered.remove(shortcut)
    }
}
