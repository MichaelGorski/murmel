import AppKit
import MurmelCore
import os

/// All notes of the user.
@MainActor @Observable final class Notes {
    private(set) var all: [Note] = []
    var problem: String?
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

    func save(_ content: NSAttributedString, to note: Note) {
        // Somebody may have thrown it away while the last words were being saved.
        guard FileManager.default.fileExists(atPath: note.file.path) else { return load() }
        perform { try store.save(content, to: note) }
        load()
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

    private func perform(_ work: () throws -> Void) {
        do { try work() } catch {
            problem = error.localizedDescription
            Logger(subsystem: "Murmel", category: "notes").error("\(error.localizedDescription)")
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
