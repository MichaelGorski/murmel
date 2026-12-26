import Foundation

/// A key with the modifiers held down for it.
public struct KeyCombo: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1), option = Modifiers(rawValue: 2), shift = Modifiers(rawValue: 4), command = Modifiers(rawValue: 8)
    }

    /// The virtual key code: the place of the key, whatever is printed on it.
    public let code: UInt16
    public let modifiers: Modifiers
    /// What is printed on the key.
    public let key: String

    public init(code: UInt16, modifiers: Modifiers, key: String) {
        self.code = code
        self.modifiers = modifiers
        self.key = key.count == 1 ? key.uppercased() : key
    }

    /// In the order macOS writes them.
    public var parts: [String] {
        [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { modifiers.contains($0.0) }.map(\.1) + [key]
    }
    public var label: String { parts.joined() }

    /// The same keys, whatever the keyboard calls them.
    func isSame(as other: KeyCombo) -> Bool { code == other.code && modifiers == other.modifiers }
}

public enum ShortcutAction: Hashable, Sendable {
    case handsFree, command, pasteLast, copyLast, note, meeting, changes
    case transform(UUID)

    public static let fixed: [ShortcutAction] = [.handsFree, .command, .pasteLast, .copyLast, .note, .meeting, .changes]

    var text: String {
        if case .transform(let id) = self { return "transform \(id.uuidString)" }
        return "\(self)"
    }

    init?(_ text: String) {
        if text.hasPrefix("transform "), let id = UUID(uuidString: String(text.dropFirst(10))) { self = .transform(id) }
        else if let action = Self.fixed.first(where: { $0.text == text }) { self = action }
        else { return nil }
    }
}

/// Which keys do what, in every app.
public struct Shortcuts: Sendable, Equatable {
    public enum Problem: Error, Equatable {
        case needsModifier, typesCharacters, belongsToTheMac
        case taken(ShortcutAction)
    }

    public private(set) var all: [ShortcutAction: KeyCombo]

    public init() {
        func combo(_ key: String, _ code: UInt16) -> KeyCombo { KeyCombo(code: code, modifiers: [.control, .option], key: key) }
        // Letters at the same place on German and English keyboards.
        all = [
            .handsFree: combo("D", 2), .command: combo("E", 14), .pasteLast: combo("V", 9), .copyLast: combo("C", 8), .note: combo("N", 45),
            .meeting: combo("M", 46), .changes: combo("O", 31),
        ]
        for (transform, (key, code)) in zip(Transform.builtIn, [("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23)] as [(String, UInt16)]) {
            all[.transform(transform.id)] = combo(key, code)
        }
    }

    public subscript(action: ShortcutAction) -> KeyCombo? { all[action] }
    public func action(for combo: KeyCombo) -> ShortcutAction? { all.first { $0.value.isSame(as: combo) }?.key }

    /// Nil takes the shortcut away.
    public mutating func set(_ combo: KeyCombo?, for action: ShortcutAction) throws(Problem) {
        guard let combo else { return all[action] = nil }
        if let problem = Self.problem(of: combo) { throw problem }
        if let other = self.action(for: combo), other != action { throw .taken(other) }
        all[action] = combo
    }

    private static let functionKeys: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    private static let arrows: Set<UInt16> = [123, 124, 125, 126]

    private static func problem(of combo: KeyCombo) -> Problem? {
        let modifiers = combo.modifiers, code = combo.code
        if functionKeys.contains(code) { return nil }
        if modifiers.isEmpty || modifiers == .shift { return .needsModifier }
        if !modifiers.contains(.control), !modifiers.contains(.command) { return .typesCharacters }
        // ⌘ with one key is what menus use: copy, quit, close.
        if modifiers == .command { return .belongsToTheMac }
        if modifiers == [.command, .shift], [18, 19, 20, 21, 23, 22, 12, 6, 48].contains(code) { return .belongsToTheMac }  // pictures of the screen, log out, redo
        if modifiers == .control, arrows.contains(code) || code == 49 { return .belongsToTheMac }
        if modifiers == [.command, .control], [3, 12, 49].contains(code) { return .belongsToTheMac }  // full screen, lock, characters
        if modifiers == [.command, .option], [53, 49].contains(code) { return .belongsToTheMac }  // quit by force, search
        return nil
    }

    // MARK: File

    private static func file(_ folder: URL) -> URL { folder.appending(path: "shortcuts.json") }

    public static func load(from folder: URL = Folders.library) -> Shortcuts {
        var shortcuts = Shortcuts()
        guard let saved = try? JSON.decoder.decode([String: KeyCombo?].self, from: Data(contentsOf: file(folder))) else { return shortcuts }
        for (text, combo) in saved { if let action = ShortcutAction(text) { shortcuts.all[action] = combo } }
        return shortcuts
    }

    /// Also writes the ones without keys, so that they do not come back as a default.
    public func save(to folder: URL = Folders.library) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let actions = Set(all.keys).union(Shortcuts().all.keys)
        let saved = Dictionary(uniqueKeysWithValues: actions.map { ($0.text, all[$0]) })
        try JSON.file.encode(saved).write(to: Self.file(folder), options: .atomic)
    }
}
