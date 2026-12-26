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
    static var title: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
    }
}
