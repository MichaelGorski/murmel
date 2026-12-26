import AppKit
import MurmelCore
import os

/// All notes of the user.
@MainActor @Observable final class Notes {
    private(set) var all: [Note] = []
    /// Notes that have a window of their own. Only one place at a time writes a note.
    var inWindows: Set<Note.ID> = []
    var problem: String?
    /// The part of `problem` that is over as soon as saving works again.
    @ObservationIgnored private var saveProblem: String?
    @ObservationIgnored let store: NoteStore
    /// The open ones. Spoken words go in at their cursor.
    @ObservationIgnored private let editors = NSMapTable<NSString, NoteEditorModel>.strongToWeakObjects()

    init(library: URL = Folders.library) {
        store = NoteStore(library: library)
        load()
    }

    func load() { all = store.all() }
    subscript(id: Note.ID) -> Note? { all.first { $0.id == id } }

    @discardableResult func create(with text: String = "") -> Note? {
        var note: Note?
        perform {
            let new = try store.create()
            if !text.isEmpty { try store.save(NSAttributedString(string: text, attributes: NoteStyle.body), to: new) }
            note = store.note(new.id)
        }
        load()
        return note
    }

    /// `keepsOld` when the file changed since it was read. Returns false when nothing was saved.
    @discardableResult func save(_ content: NSAttributedString, to note: Note, keepsOld: Bool = false) -> Bool {
        defer { load() }
        // Somebody may have thrown it away while the last words were being saved.
        guard FileManager.default.fileExists(atPath: note.file.path) else { return true }
        guard perform({ try store.save(content, to: note, keepsOld: keepsOld) }) else {
            saveProblem = problem
            return false
        }
        if problem == saveProblem { problem = nil }
        saveProblem = nil
        return true
    }

    // MARK: Speaking

    func opened(_ editor: NoteEditorModel, for id: Note.ID) { editors.setObject(editor, forKey: id as NSString) }
    func closed(_ editor: NoteEditorModel, for id: Note.ID) { if editors.object(forKey: id as NSString) === editor { editors.removeObject(forKey: id as NSString) } }

    /// Adds spoken words to a note, open or not. Returns false when there is no such note.
    func add(_ words: String, to id: Note.ID) -> Bool {
        guard let note = store.note(id) else { return false }
        if let editor = editors.object(forKey: id as NSString), editor.add(words) { return true }
        guard let old = try? store.content(of: note) else { return false }
        let content = NSMutableAttributedString(attributedString: old)
        content.append(NSAttributedString(string: NoteStyle.separator(after: old.string.last, isAtEnd: true) + NoteStyle.written(words), attributes: NoteStyle.body))
        return save(content, to: note)
    }

    /// A note that never got a word does not stay. One that was emptied does, because of its earlier versions.
    func removeIfEmpty(_ id: Note.ID) -> Bool {
        guard editors.object(forKey: id as NSString) == nil, let note = store.note(id), (try? store.content(of: note))?.length == 0,
            store.versions(of: note).isEmpty else { return false }
        defer { load() }
        return perform { try FileManager.default.removeItem(at: note.file) }
    }

    func pin(_ note: Note) { perform { try store.pin(note, !note.isPinned) }; load() }

    func restore(_ version: NoteStore.Version, of note: Note) { perform { try store.restore(version, of: note) }; load() }

    /// An empty note simply goes; anything else goes to the Trash.
    func remove(_ note: Note, onDone: @escaping @MainActor () -> Void = {}) {
        NSWorkspace.shared.recycle([note.file]) { _, error in
            Task { @MainActor in
                if let error { self.problem = error.localizedDescription } else { onDone() }
                self.load()
            }
        }
    }

    @discardableResult private func perform(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            return true
        } catch {
            problem = error.localizedDescription
            Logger(subsystem: "Murmel", category: "notes").error("\(error.localizedDescription)")
            return false
        }
    }
}

enum NoteStyle {
    static let size: CGFloat = 15
    static var paragraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 4
        return style
    }
    static var body: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
    }
    /// What stands between the words that are there and the ones that are spoken next: at the end they are a new paragraph.
    static func separator(after last: Character?, isAtEnd: Bool) -> String {
        guard let last, !last.isWhitespace else { return "" }
        return isAtEnd ? "\n" : " "
    }
    /// Spoken lists get the same points as the ones made with the button.
    static func written(_ words: String) -> String {
        words.split(separator: "\n", omittingEmptySubsequences: false).map { $0.hasPrefix("- ") ? "•\t" + $0.dropFirst(2) : $0 }.joined(separator: "\n")
    }
    static var title: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
    }
}
