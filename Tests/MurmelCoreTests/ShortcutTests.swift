import Foundation
import Testing
@testable import MurmelCore

private func combo(_ key: String, _ code: UInt16, _ modifiers: KeyCombo.Modifiers) -> KeyCombo { KeyCombo(code: code, modifiers: modifiers, key: key) }

@Test func aShortcutReadsLikeInAMenu() {
    #expect(combo("V", 9, [.option, .control]).label == "⌃⌥V")
    #expect(combo("v", 9, [.command, .shift]).parts == ["⇧", "⌘", "V"])
    #expect(combo("Space", 49, [.control]).label == "⌃Space")
}

@Test func onlyUsableShortcutsAreTaken() throws {
    var shortcuts = Shortcuts()
    #expect(throws: Shortcuts.Problem.needsModifier) { try shortcuts.set(combo("V", 9, []), for: .note) }
    #expect(throws: Shortcuts.Problem.needsModifier) { try shortcuts.set(combo("V", 9, [.shift]), for: .note) }
    // Option types characters on a German keyboard, and macOS refuses it.
    #expect(throws: Shortcuts.Problem.typesCharacters) { try shortcuts.set(combo("L", 37, [.option]), for: .note) }
    #expect(throws: Shortcuts.Problem.typesCharacters) { try shortcuts.set(combo("L", 37, [.option, .shift]), for: .note) }
    for (key, code, modifiers): (String, UInt16, KeyCombo.Modifiers) in [("C", 8, .command), ("Q", 12, .command), ("Space", 49, .command), ("4", 21, [.command, .shift]), ("←", 123, .control), ("F", 3, [.control, .command])] {
        #expect(throws: Shortcuts.Problem.belongsToTheMac) { try shortcuts.set(combo(key, code, modifiers), for: .note) }
    }
    try shortcuts.set(combo("F13", 105, []), for: .note)
    #expect(shortcuts[.note]?.label == "F13")
}

@Test func aShortcutBelongsToOneAction() throws {
    var shortcuts = Shortcuts()
    let used = try #require(shortcuts[.pasteLast])
    #expect(throws: Shortcuts.Problem.taken(.pasteLast)) { try shortcuts.set(used, for: .note) }
    // Setting the same one again is no conflict, and a removed one is free.
    try shortcuts.set(used, for: .pasteLast)
    try shortcuts.set(nil, for: .pasteLast)
    #expect(shortcuts[.pasteLast] == nil)
    try shortcuts.set(used, for: .note)
    #expect(shortcuts.action(for: used) == .note)
}

@Test func shortcutsAreKept() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(try Shortcuts.load(from: folder) == Shortcuts())
    var shortcuts = Shortcuts()
    let own = UUID()
    try shortcuts.set(combo("9", 25, [.control, .option]), for: .transform(own))
    try shortcuts.set(nil, for: .meeting)
    try shortcuts.save(to: folder)
    let read = try Shortcuts.load(from: folder)
    #expect(read == shortcuts && read[.meeting] == nil && read[.transform(own)]?.label == "⌃⌥9")
    // The built-in transforms have theirs from the start, and every default can be used.
    #expect(Shortcuts()[.transform(Transform.builtIn[0].id)]?.label == "⌃⌥1")
    for (action, combo) in Shortcuts().all {
        var others = Shortcuts()
        try others.set(nil, for: action)
        try others.set(combo, for: action)
    }
}
