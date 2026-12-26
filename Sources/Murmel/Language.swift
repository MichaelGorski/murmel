import Foundation
import MurmelCore
import os

/// Words, snippets, styles, transforms and shortcuts: everything the user set up for the text.
@MainActor @Observable final class Language {
    private(set) var words: [WordEntry] = []
    private(set) var snippets: [Snippet] = []
    private(set) var style = StyleSettings()
    private(set) var transforms: [Transform] = Transform.builtIn
    private(set) var shortcuts = Shortcuts()
    var problem: String?
    /// Called when a key does something else than before.
    @ObservationIgnored var onShortcuts: () -> Void = {}
    @ObservationIgnored private let library: URL

    init(library: URL = Folders.library) {
        self.library = library
        load()
    }

    /// Also after a visit to another app, because the files can be edited anywhere.
    func load() {
        words = WordList(folder: library).entries()
        style = .load(from: library)
        perform { snippets = try SnippetStore(folder: library).all() }
        perform { transforms = try Transform.all(in: library) }
        let shortcuts = Shortcuts.load(from: library)
        if shortcuts != self.shortcuts {
            self.shortcuts = shortcuts
            onShortcuts()
        }
    }

    // MARK: Words

    func add(_ entries: [WordEntry]) { perform { try WordList(folder: library).add(entries) }; load() }
    func remove(_ entries: [WordEntry]) { perform { try WordList(folder: library).remove(entries) }; load() }
    func replace(_ old: WordEntry, with new: WordEntry) { perform { try WordList(folder: library).replace(old, with: new) }; load() }

    // MARK: Snippets

    func save(_ snippet: Snippet) {
        var all = snippets
        if let index = all.firstIndex(where: { $0.id == snippet.id }) { all[index] = snippet } else { all.append(snippet) }
        save(all)
    }
    func add(_ new: [Snippet]) {
        let known = Set(snippets.map { $0.trigger.lowercased() })
        save(snippets + new.filter { !known.contains($0.trigger.lowercased()) })
    }
    func remove(_ removed: [Snippet]) { save(snippets.filter { snippet in !removed.contains { $0.id == snippet.id } }) }
    private func save(_ all: [Snippet]) {
        perform {
            try SnippetStore(folder: library).save(all)
            snippets = all
        }
    }

    // MARK: Style

    func change(_ change: (inout StyleSettings) -> Void) {
        var new = style
        change(&new)
        guard new != style else { return }
        perform {
            try new.save(to: library)
            style = new
        }
    }

    // MARK: Transforms

    func transform(_ id: UUID?) -> Transform? { transforms.first { $0.id == id } }

    func save(_ transform: Transform) {
        var all = transforms
        if let index = all.firstIndex(where: { $0.id == transform.id }) { all[index] = transform } else { all.append(transform) }
        save(all)
    }
    func remove(_ transform: Transform) {
        save(transforms.filter { $0.id != transform.id })
        try? set(nil, for: .transform(transform.id))
    }
    /// Brings back the built-in ones as they were. Own ones stay.
    func resetTransforms() {
        let builtIn = Set(Transform.builtIn.map(\.id))
        save(Transform.builtIn + transforms.filter { !builtIn.contains($0.id) })
    }
    private func save(_ all: [Transform]) {
        perform {
            try Transform.save(all, in: library)
            transforms = all
        }
    }

    // MARK: Shortcuts

    func set(_ combo: KeyCombo?, for action: ShortcutAction) throws(Shortcuts.Problem) {
        var new = shortcuts
        try new.set(combo, for: action)
        shortcuts = new
        perform { try new.save(to: library) }
        onShortcuts()
    }

    func resetShortcuts() {
        shortcuts = Shortcuts()
        perform { try shortcuts.save(to: library) }
        onShortcuts()
    }

    private func perform(_ work: () throws -> Void) {
        do { try work() } catch {
            problem = error.localizedDescription
            Logger(subsystem: "Murmel", category: "language").error("\(error.localizedDescription)")
        }
    }
}
