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
    /// Files that were already complained about.
    @ObservationIgnored private var reported: Set<String> = []

    init(library: URL = Folders.library) {
        self.library = library
        load()
        // A transform that was never saved, because Murmel ended while it was being made, must not keep its keys.
        guard problem == nil else { return }
        for case .transform(let id) in shortcuts.all.keys where transform(id) == nil { try? shortcuts.set(nil, for: .transform(id)) }
    }

    /// Also after a visit to another app and before every change, because the files can be edited anywhere.
    func load() {
        read { words = try WordList(folder: library).entries() }
        read { style = try .load(from: library) }
        read { snippets = try SnippetStore(folder: library).all() }
        read { transforms = try Transform.all(in: library) }
        read {
            let shortcuts = try Shortcuts.load(from: library)
            guard shortcuts != self.shortcuts else { return }
            self.shortcuts = shortcuts
            onShortcuts()
        }
    }

    /// Keeps what is known when a file cannot be read, and says so once.
    private func read(_ work: () throws -> Void) {
        do { try work() } catch { if reported.insert(error.localizedDescription).inserted { problem = error.localizedDescription } }
    }

    // MARK: Words

    func add(_ entries: [WordEntry]) { perform { try WordList(folder: library).add(entries) }; load() }
    func remove(_ entries: [WordEntry]) { perform { try WordList(folder: library).remove(entries) }; load() }
    func replace(_ old: WordEntry, with new: WordEntry) { perform { try WordList(folder: library).replace(old, with: new) }; load() }

    // MARK: Snippets

    func save(_ snippet: Snippet) {
        load()
        var all = snippets
        if let index = all.firstIndex(where: { $0.id == snippet.id }) { all[index] = snippet } else { all.append(snippet) }
        save(all)
    }
    func add(_ new: [Snippet]) {
        load()
        let known = Set(snippets.map { $0.trigger.lowercased() })
        save(snippets + new.filter { !known.contains($0.trigger.lowercased()) })
    }
    func remove(_ removed: [Snippet]) {
        load()
        save(snippets.filter { snippet in !removed.contains { $0.id == snippet.id } })
    }
    private func save(_ all: [Snippet]) {
        perform {
            try SnippetStore(folder: library).save(all)
            snippets = all
        }
    }

    // MARK: Style

    func change(_ change: (inout StyleSettings) -> Void) {
        load()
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
        load()
        var all = transforms
        if let index = all.firstIndex(where: { $0.id == transform.id }) { all[index] = transform } else { all.append(transform) }
        save(all)
    }
    func remove(_ transform: Transform) {
        load()
        save(transforms.filter { $0.id != transform.id })
        try? set(nil, for: .transform(transform.id))
    }
    /// Brings back the built-in ones as they were. Own ones stay.
    func resetTransforms() {
        load()
        let builtIn = Set(Transform.builtIn.map(\.id))
        save(Transform.builtIn + transforms.filter { !builtIn.contains($0.id) })
    }
    private func save(_ all: [Transform]) {
        perform {
            try Transform.save(all, in: library)
            transforms = all
            // The keys of a new one work from now on.
            onShortcuts()
        }
    }

    // MARK: Shortcuts

    func set(_ combo: KeyCombo?, for action: ShortcutAction) throws(Shortcuts.Problem) {
        load()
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
