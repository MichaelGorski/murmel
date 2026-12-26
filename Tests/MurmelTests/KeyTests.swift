import AppKit
import Carbon.HIToolbox
import MurmelCore
import Testing
@testable import Murmel

private let rightOption = CGKeyCode(kVK_RightOption), space = CGKeyCode(kVK_Space)

@MainActor private func makeMonitor(_ key: DictationKey = .rightOption) -> (KeyMonitor, () -> [Hotkey.Action]) {
    let monitor = KeyMonitor(escape: nil)
    // Every event comes a while after the last one, but soon enough for a tap.
    var time = 100.0
    monitor.now = { time += 0.05; return time }
    monitor.chosen = { key }
    var actions: [Hotkey.Action] = []
    monitor.onAction = { actions.append($0) }
    return (monitor, { actions })
}

@MainActor @Test func onlyTheChosenKeyDictates() {
    for key in DictationKey.allCases {
        let (monitor, actions) = makeMonitor(key)
        for other in DictationKey.allCases where other != key { monitor.received(.flagsChanged, code: other.code, flags: other.mask) }
        #expect(actions().isEmpty)
        monitor.received(.flagsChanged, code: key.code, flags: key.mask)
        #expect(actions() == [.start], "\(key.name)")
        // A short tap goes on without the key.
        monitor.received(.flagsChanged, code: key.code, flags: 0)
        #expect(monitor.isHandsFree && actions() == [.start])
    }
}

private let fn = DictationKey.function, globe = GlobeFilter.globe

/// What the Mac sent when somebody tapped fn twice: macOS makes a key of its own out of it, which is no typing.
@MainActor @Test func tappingFnTwiceSpeaksHandsFree() {
    let (monitor, actions) = makeMonitor(fn)
    for _ in 0..<2 {
        monitor.received(.flagsChanged, code: fn.code, flags: fn.mask)
        monitor.received(.flagsChanged, code: fn.code, flags: 0)
        monitor.received(.keyDown, code: globe, flags: fn.mask)
    }
    #expect(actions() == [.start] && monitor.isHandsFree && monitor.lastInput == 0)
}

@MainActor @Test func fnAndSpaceSpeaksHandsFree() {
    let (monitor, actions) = makeMonitor(fn)
    func press() {
        monitor.received(.flagsChanged, code: fn.code, flags: fn.mask)
        monitor.received(.keyDown, code: space, flags: fn.mask)
        monitor.received(.flagsChanged, code: fn.code, flags: 0)
    }
    press()
    #expect(actions() == [.start] && monitor.isHandsFree && monitor.lastInput == 0)
    // Typing goes on in between.
    monitor.received(.keyDown, code: space, flags: 0)
    #expect(actions() == [.start] && monitor.isHandsFree)
    press()
    #expect(actions() == [.start, .finish] && !monitor.isHandsFree)
}

@MainActor @Test func fnWithAnotherKeyIsNotADictation() {
    let (monitor, actions) = makeMonitor(fn)
    monitor.received(.flagsChanged, code: fn.code, flags: fn.mask)
    monitor.received(.keyDown, code: CGKeyCode(kVK_ForwardDelete), flags: fn.mask)
    monitor.received(.flagsChanged, code: fn.code, flags: 0)
    #expect(actions() == [.start, .discard] && !monitor.isHandsFree)
    // Without fn as the dictation key, Space is only a space.
    let (other, others) = makeMonitor(.rightOption)
    other.received(.flagsChanged, code: rightOption, flags: DictationKey.rightOption.mask)
    other.received(.keyDown, code: space, flags: DictationKey.rightOption.mask)
    #expect(others() == [.start, .discard])
}

@Test func onlyTheEmojiWindowAndFnWithSpaceAreHeldBack() {
    let flags = CGEventFlags.maskSecondaryFn
    #expect(GlobeFilter.holdsBack(globe, flags.rawValue) && GlobeFilter.holdsBack(globe, 0) && GlobeFilter.holdsBack(space, flags.rawValue))
    #expect(!GlobeFilter.holdsBack(space, 0) && !GlobeFilter.holdsBack(space, flags.union([.maskControl, .maskCommand]).rawValue))
    // The arrows and F keys carry the flag of fn as well.
    for code in [kVK_LeftArrow, kVK_F5, kVK_ForwardDelete, kVK_ANSI_A] { #expect(!GlobeFilter.holdsBack(CGKeyCode(code), flags.rawValue)) }
}

/// Two centres stand for two apps: macOS says yes to both unless one wants the keys alone.
@MainActor @Test func aShortcutThatIsTakenIsNoticed() {
    let combo = KeyCombo(code: UInt16(kVK_F19), modifiers: [.control, .option, .shift, .command], key: "F19")
    let first = HotkeyCenter(), second = HotkeyCenter()
    #expect(first.register([(combo, { _ in })]).isEmpty)
    #expect(second.register([(combo, { _ in })]) == [combo])
    first.register([])
    #expect(second.register([(combo, { _ in })]).isEmpty)
    second.register([])
}

@MainActor @Test func theLeftKeyOfTheSameNameDoesNotDictate() {
    let (monitor, actions) = makeMonitor()
    monitor.received(.flagsChanged, code: CGKeyCode(kVK_Option), flags: 0x20 | CGEventFlags.maskAlternate.rawValue)
    #expect(actions().isEmpty)
}

@MainActor @Test func aShortcutWithTheKeyIsNotADictation() {
    let (monitor, actions) = makeMonitor()
    // ⇧ first, then the key: somebody types "»".
    monitor.received(.flagsChanged, code: rightOption, flags: DictationKey.rightOption.mask | CGEventFlags.maskShift.rawValue)
    #expect(actions().isEmpty)
    // The key first, then a letter.
    monitor.received(.flagsChanged, code: rightOption, flags: 0)
    monitor.received(.flagsChanged, code: rightOption, flags: DictationKey.rightOption.mask)
    monitor.received(.keyDown, code: CGKeyCode(kVK_ANSI_L), flags: DictationKey.rightOption.mask)
    #expect(actions() == [.start, .discard])
}

@MainActor @Test func escapeBelongsToMurmelOnlyWhenItIsNeeded() {
    let (monitor, actions) = makeMonitor()
    var escapes = 0
    monitor.onEscape = { escapes += 1 }
    #expect(!monitor.hasEscape)
    monitor.handle(.escape)
    #expect(escapes == 0)
    monitor.handle(.toggle)
    #expect(monitor.hasEscape)
    monitor.handle(.escape)
    #expect(actions() == [.start, .cancel] && !monitor.hasEscape)
    monitor.needsEscape = true
    monitor.handle(.escape)
    #expect(escapes == 1 && monitor.hasEscape)
    monitor.needsEscape = false
    #expect(!monitor.hasEscape)
}

@MainActor @Test func aNewKeyWorksAtOnce() {
    let monitor = KeyMonitor(escape: nil)
    var key = DictationKey.rightOption, count = 0
    monitor.chosen = { key }
    monitor.onAction = { _ in count += 1 }
    key = .rightCommand
    monitor.received(.flagsChanged, code: rightOption, flags: DictationKey.rightOption.mask)
    #expect(count == 0)
    monitor.received(.flagsChanged, code: DictationKey.rightCommand.code, flags: DictationKey.rightCommand.mask)
    #expect(count == 1)
}

/// ⌃⌥E: the keys of the shortcut come up in any order, and a held key repeats itself.
@MainActor @Test func theKeysOfAShortcutDoNotDisturbIt() {
    let (monitor, actions) = makeMonitor()
    let e = CGKeyCode(kVK_ANSI_E), control = CGKeyCode(kVK_Control)
    monitor.handle(shortcut: .down)
    monitor.received(.keyDown, code: e, flags: 0)
    monitor.received(.flagsChanged, code: control, flags: 0)
    monitor.handle(shortcut: .up)
    monitor.received(.flagsChanged, code: CGKeyCode(kVK_Option), flags: 0)
    #expect(actions() == [.start] && monitor.isHandsFree)
    let later = monitor.now() + 5
    monitor.now = { later }
    monitor.handle(shortcut: .down)
    monitor.received(.flagsChanged, code: control, flags: 0)
    monitor.handle(shortcut: .up)
    #expect(actions() == [.start, .finish])
    // The dictation key itself still knows "@".
    monitor.received(.flagsChanged, code: rightOption, flags: DictationKey.rightOption.mask)
    monitor.received(.keyDown, code: CGKeyCode(kVK_ANSI_L), flags: DictationKey.rightOption.mask)
    #expect(actions() == [.start, .finish, .start, .discard])
}

@MainActor @Test func anOwnShortcutDoesNotMoveTheCursor() {
    let (monitor, _) = makeMonitor()
    monitor.isOwnShortcut = { code, _ in code == CGKeyCode(kVK_ANSI_D) }
    monitor.received(.keyDown, code: CGKeyCode(kVK_ANSI_D), flags: 0)
    #expect(monitor.lastInput == 0)
    monitor.received(.keyDown, code: CGKeyCode(kVK_ANSI_E), flags: 0)
    #expect(monitor.lastInput > 0)
}

@MainActor @Test func theModelKnowsItsOwnKeys() throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library, preferences: testPreferences()), keys = model.dictation.keys
    let flags = CGEventFlags([.maskControl, .maskAlternate]).rawValue
    #expect(keys.isOwnShortcut(CGKeyCode(kVK_ANSI_D), flags) && !keys.isOwnShortcut(CGKeyCode(kVK_ANSI_D), 0) && !keys.isOwnShortcut(CGKeyCode(kVK_ANSI_K), flags))
    model.preferences.dictationKey = .function
    #expect(keys.chosen() == .function)
}

@MainActor @Test func aWholeLineOfCodeIsNoSelection() {
    let code = "com.microsoft.VSCode"
    #expect(!TextInserter.isSelection("let a = 1\n", in: code) && TextInserter.isSelection("let a = 1", in: code))
    #expect(TextInserter.isSelection("let a = 1\nlet b = 2\n", in: code) && TextInserter.isSelection("Ein Satz.\n", in: "com.apple.mail"))
    #expect(!TextInserter.isSelection(" \n", in: nil))
    // VS Code says itself whether something was selected. A line chosen with three clicks ends the same way.
    func marks(_ isEmpty: Bool) -> Data { Data("vscode-editor-data{\"version\":1,\"isFromEmptySelection\":\(isEmpty)}".data(using: .utf16LittleEndian)!) }
    #expect(TextInserter.isSelection("let a = 1\n", in: code, marks: marks(false)) && !TextInserter.isSelection("let a = 1\n", in: code, marks: marks(true)))
}

@MainActor @Test func typingAndClickingMoveTheCursorButTheBarDoesNot() {
    let (monitor, _) = makeMonitor()
    monitor.isOwnClick = { true }
    monitor.received(.leftMouseDown, code: 0, flags: 0)
    #expect(monitor.lastInput == 0)
    monitor.isOwnClick = { false }
    monitor.received(.leftMouseDown, code: 0, flags: 0)
    let click = monitor.lastInput
    #expect(click > 0)
    monitor.received(.keyDown, code: space, flags: 0)
    #expect(monitor.lastInput >= click)
}

@MainActor private func press(_ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags) throws -> KeyCombo {
    let event = try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)))
    return try #require(KeyCombo(event))
}

@MainActor @Test func pressedKeysBecomeAShortcut() throws {
    #expect(try press(kVK_ANSI_K, "k", [.control, .option]).label == "⌃⌥K")
    #expect(try press(kVK_Space, " ", [.command, .shift]).label == "⇧⌘Space")
    #expect(try press(kVK_F5, "\u{F708}", []).label == "F5")
    #expect(KeyCombo.Modifiers([.control, .option, .shift, .command]).carbon == UInt32(controlKey | optionKey | shiftKey | cmdKey))
}

@MainActor @Test func everyRefusedShortcutSaysWhy() throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library)
    func problem(_ combo: KeyCombo) -> String? {
        do throws(Shortcuts.Problem) {
            try model.language.set(combo, for: .note)
            return nil
        } catch { return error.text(model) }
    }
    #expect(problem(try press(kVK_ANSI_K, "k", [])) == "Hold ⌃, ⌥ or ⌘ as well")
    #expect(problem(try press(kVK_ANSI_K, "k", [.option])) == "⌥ alone types characters. Add ⌃ or ⌘")
    #expect(problem(try press(kVK_ANSI_C, "c", [.command])) == "macOS uses these keys")
    #expect(problem(try press(kVK_ANSI_D, "d", [.control, .option])) == "Already used for “Speak hands-free”")
    #expect(problem(try press(kVK_ANSI_1, "1", [.control, .option])) == "Already used for “Polish”")
    #expect(problem(try press(kVK_ANSI_K, "k", [.control, .option])) == nil)
    #expect(try Shortcuts.load(from: library)[.note]?.key == "K")
}

@Test func theLetterOfAShortcutIsFoundOnTheKeyboard() async {
    // C and V are at the same place on German and English keyboards, Z is not.
    #expect(await TextInserter.key("c") == kVK_ANSI_C)
    #expect(await TextInserter.key("v") == kVK_ANSI_V)
    #expect([kVK_ANSI_Z, kVK_ANSI_Y].contains(await TextInserter.key("z")))
}
