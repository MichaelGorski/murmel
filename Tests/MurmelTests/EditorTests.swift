import AppKit
import MurmelCore
import SwiftUI
import Testing
@testable import Murmel

/// A note in an editor.
@MainActor private func edit(_ text: String = "", _ work: (NoteEditorModel, Notes, Note) throws -> Void) throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let notes = Notes(library: library), note = try #require(notes.create(with: text)), editor = NoteEditorModel()
    editor.view.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
    editor.open(note, in: notes)
    try work(editor, notes, note)
}

@MainActor private func type(_ text: String, in editor: NoteEditorModel) { editor.view.insertText(text, replacementRange: editor.view.selectedRange()) }
@MainActor private func pressReturn(in editor: NoteEditorModel) { editor.view.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
@MainActor private func select(_ text: String, in editor: NoteEditorModel) { editor.view.setSelectedRange((editor.view.string as NSString).range(of: text)) }

@MainActor @Test func aNewNoteStartsWithItsHeading() throws {
    try edit { editor, notes, note in
        #expect(editor.active == [.title])
        type("Einkauf", in: editor)
        pressReturn(in: editor)
        #expect(editor.active.isEmpty)
        type("Milch", in: editor)
        editor.save()
        #expect(notes[note.id]?.title == "Einkauf" && notes[note.id]?.preview == "Milch")
        let content = try notes.store.content(of: note)
        #expect((content.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 24)
        #expect((content.attribute(.font, at: content.length - 1, effectiveRange: nil) as? NSFont)?.pointSize == NoteStyle.size)
    }
}

@MainActor @Test func aListGoesOnAndEndsInAnEmptyLine() throws {
    try edit("Plan\n") { editor, _, _ in
        editor.view.setSelectedRange(NSRange(location: 5, length: 0))
        editor.apply(.list)
        type("Eins", in: editor)
        pressReturn(in: editor)
        type("Zwei", in: editor)
        #expect(editor.active == [.list])
        pressReturn(in: editor)
        pressReturn(in: editor)
        #expect(editor.view.string == "Plan\n•\tEins\n•\tZwei\n" && editor.active.isEmpty)
    }
}

@MainActor @Test func aDoneToDoIsFollowedByAnOpenOne() throws {
    try edit("☑\tBrot") { editor, _, _ in
        editor.view.setSelectedRange(NSRange(location: 6, length: 0))
        pressReturn(in: editor)
        #expect(editor.view.string == "☑\tBrot\n☐\t")
        editor.view.tick(at: 0)
        editor.view.tick(at: 7)
        #expect(editor.view.string == "☐\tBrot\n☑\t")
    }
}

@MainActor @Test func severalLinesBecomeAListAndBack() throws {
    try edit("Eins\n•\tZwei\nDrei") { editor, _, _ in
        editor.view.selectAll(nil)
        editor.apply(.check)
        #expect(editor.view.string == "☐\tEins\n☐\tZwei\n☐\tDrei")
        editor.view.selectAll(nil)
        editor.apply(.check)
        #expect(editor.view.string == "Eins\nZwei\nDrei")
        editor.view.selectAll(nil)
        editor.apply(.list)
        #expect(editor.view.string == "•\tEins\n•\tZwei\n•\tDrei")
    }
}

@MainActor @Test func wordsBecomeBoldAndItalicAndBack() throws {
    try edit("Milch und Brot") { editor, notes, note in
        select("Milch", in: editor)
        editor.apply(.bold)
        editor.apply(.italic)
        #expect(editor.active == [.bold, .italic])
        select("Brot", in: editor)
        #expect(editor.active.isEmpty)
        select("Milch", in: editor)
        editor.apply(.bold)
        #expect(editor.active == [.italic])
        editor.save()
        let font = try #require(try notes.store.content(of: note).attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: font).contains(.italicFontMask))
    }
}

/// The colour of the text must follow the look of the Mac, also after the note was saved in the other one.
@MainActor @Test func aNoteWrittenInTheDarkIsReadableInTheLight() throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    for (written, read) in [(NSAppearance.Name.darkAqua, NSAppearance.Name.aqua), (.aqua, .darkAqua)] {
        let notes = Notes(library: library)
        var note: Note!
        NSAppearance(named: written)!.performAsCurrentDrawingAppearance {
            note = notes.create(with: "Einkauf")
            let editor = NoteEditorModel()
            editor.open(note, in: notes)
            editor.view.setSelectedRange(NSRange(location: 7, length: 0))
            type(" heute", in: editor)
            editor.save()
        }
        let editor = NoteEditorModel()
        editor.open(note, in: notes)
        let color = try #require(editor.view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        var brightness: CGFloat = 0
        NSAppearance(named: read)!.performAsCurrentDrawingAppearance { brightness = color.usingColorSpace(.sRGB)!.brightnessComponent }
        #expect(read == .aqua ? brightness < 0.3 : brightness > 0.7, "written in \(written.rawValue)")
    }
}

@MainActor @Test func aLargePictureIsMadeSmaller() throws {
    let large = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 4_000, pixelsHigh: 1_000, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let jpeg = try #require(large.representation(using: .jpeg, properties: [:])), png = try #require(large.representation(using: .png, properties: [:]))
    let photo = try #require(NoteEditorModel.reduced(jpeg)), screen = try #require(NoteEditorModel.reduced(png))
    #expect(photo.ending == "jpeg" && screen.ending == "png")
    #expect(NSBitmapImageRep(data: photo.data)?.pixelsWide == 1_920 && NSBitmapImageRep(data: photo.data)?.pixelsHigh == 480)
    #expect(NoteEditorModel.reduced(Data("kein Bild".utf8)) == nil)

    try edit("Bilder") { editor, notes, note in
        editor.insert(picture: screen.data)
        editor.save()
        let content = try notes.store.content(of: note)
        var pictures = 0
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, _, _ in
            if let picture = (value as? NSTextAttachment)?.fileWrapper?.regularFileContents, NSBitmapImageRep(data: picture)?.pixelsWide == 1_920 { pictures += 1 }
        }
        #expect(pictures == 1 && notes[note.id]?.text.contains("\u{FFFC}") == false)
    }
}

@MainActor @Test func nothingIsSavedOverANoteThatCannotBeRead() throws {
    try edit("Wichtig") { editor, notes, note in
        try FileManager.default.removeItem(at: note.file)
        try Data("kaputt".utf8).write(to: note.file)
        editor.open(note, in: notes)
        #expect(!editor.view.isEditable && notes.problem != nil)
        editor.apply(.bold)
        editor.save()
        #expect(try Data(contentsOf: note.file) == Data("kaputt".utf8))
    }
}

/// The note is open here, and TextEdit or another window writes into it.
@MainActor @Test func whatAnotherPlaceWroteIsNeverLost() throws {
    try edit("Alt") { editor, notes, note in
        let other = NoteEditorModel()
        other.open(note, in: notes)
        type("Neu, lang und wichtig. ", in: other)
        other.save()
        #expect(editor.plain == "Alt")
        // Nothing was typed here, so the new text is shown.
        editor.refresh()
        #expect(editor.plain.contains("wichtig"))
        type("Von dort. ", in: other)
        other.save()
        type("Von hier. ", in: editor)
        editor.save()
        let old = try notes.store.versions(of: note).map { try notes.store.content(of: $0).string }
        #expect(notes[note.id]?.text.contains("Von hier.") == true && old.contains { $0.contains("Von dort.") })
    }
}

@MainActor @Test func whatCouldNotBeSavedIsTriedAgain() throws {
    try edit("Alt") { editor, notes, note in
        let folder = notes.store.folder
        type("Neu ", in: editor)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        editor.save()
        #expect(notes.problem != nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        editor.save()
        #expect(notes[note.id]?.text.contains("Neu") == true && notes.problem == nil)
    }
}

@MainActor @Test func whatIsTypedIsSavedByItself() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let notes = Notes(library: library), note = try #require(notes.create()), editor = NoteEditorModel()
    editor.open(note, in: notes)
    type("Einkauf", in: editor)
    await until { notes[note.id]?.title == "Einkauf" }
}

// MARK: Speaking

@MainActor @Test func spokenWordsGoInAtTheCursor() throws {
    try edit { editor, notes, note in
        // Only a window can undo.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = editor.scroll
        #expect(notes.add("Ich habe eine Idee.", to: note.id))
        #expect(editor.plain == "Ich habe eine Idee." && editor.active.isEmpty)
        // Saved at once, in ordinary letters and not as a heading.
        let content = try notes.store.content(of: note)
        #expect(content.string == "Ich habe eine Idee." && (content.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == NoteStyle.size)
        // The next time is a new paragraph.
        #expect(notes.add("Und noch eine.", to: note.id))
        #expect(editor.plain == "Ich habe eine Idee.\nUnd noch eine.")
        // In the middle it is part of the sentence, and what is selected stays.
        select("habe", in: editor)
        // Undo takes back what happened since the last event.
        RunLoop.current.run(until: .now + 0.01)
        #expect(notes.add("wirklich", to: note.id))
        #expect(editor.plain == "Ich habe wirklich eine Idee.\nUnd noch eine.")
        editor.view.undoManager?.undo()
        #expect(editor.plain == "Ich habe eine Idee.\nUnd noch eine.")
    }
}

@MainActor @Test func spokenWordsStandUnderTheHeading() throws {
    try edit { editor, notes, note in
        type("Einkauf", in: editor)
        #expect(notes.add("Wir brauchen:\n- Milch\n- Brot", to: note.id))
        #expect(editor.plain == "Einkauf\nWir brauchen:\n•\tMilch\n•\tBrot")
        let content = try notes.store.content(of: note)
        #expect((content.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 24)
        #expect((content.attribute(.font, at: 10, effectiveRange: nil) as? NSFont)?.pointSize == NoteStyle.size)
        // Behind the sign of a to-do they belong to it.
        type("\n☐\t", in: editor)
        #expect(notes.add("Anna anrufen", to: note.id) && editor.plain.hasSuffix("\n☐\tAnna anrufen"))
    }
}

@MainActor @Test func aClosedNoteGetsItsWordsToo() throws {
    try edit("Alt") { editor, notes, note in
        editor.close()
        #expect(notes.add("Neu", to: note.id) && notes[note.id]?.text == "Alt\nNeu" && editor.plain == "Alt")
        try FileManager.default.removeItem(at: note.file)
        #expect(!notes.add("Zu spät", to: note.id) && !FileManager.default.fileExists(atPath: note.file.path))
    }
}

@MainActor @Test func onlyANoteWithoutAnyWordGoes() throws {
    try edit { editor, notes, note in
        #expect(!notes.removeIfEmpty(note.id))  // still open
        editor.close()
        #expect(notes.removeIfEmpty(note.id) && notes.all.isEmpty)
    }
    try edit("Alt") { editor, notes, note in
        editor.view.selectAll(nil)
        type("", in: editor)
        editor.close()
        #expect(notes[note.id]?.text == "" && !notes.removeIfEmpty(note.id))  // its earlier version is still there
    }
}
