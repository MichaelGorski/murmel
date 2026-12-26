import AppKit
import Foundation
import Testing
@testable import MurmelCore

private func text(_ text: String) -> NSAttributedString { NSAttributedString(string: text) }

@Test func aNoteKeepsTextFormattingAndPictures() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = NoteStore(library: library)
    #expect(store.all().isEmpty)
    let note = try store.create(now: Date(timeIntervalSince1970: 1_800_000_000))
    let content = NSMutableAttributedString(string: "Einkauf\nMilch und Brot\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
    let picture = FileWrapper(regularFileWithContents: try #require(NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation))
    picture.preferredFilename = "Bild.tiff"
    content.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: picture)))
    try store.save(content, to: note)

    let read = try store.content(of: note)
    #expect(read.string.hasPrefix("Einkauf\nMilch und Brot\n"))
    #expect((read.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true)
    #expect((read.attribute(.attachment, at: read.length - 1, effectiveRange: nil) as? NSTextAttachment)?.fileWrapper?.regularFileContents != nil)
    let found = try #require(store.all().first)
    #expect(found.title == "Einkauf")
    #expect(found.preview == "Milch und Brot")
    #expect(found.created == Date(timeIntervalSince1970: 1_800_000_000))
}

@Test func thePreviewReadsLikeASentence() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = NoteStore(library: library), note = try store.create()
    try store.save(NSAttributedString(string: "Start\nBis Februar:\n•\tVideo\n☐\tFotos\n☑\tTexte\nDanke"), to: note)
    #expect(store.all().first?.preview == "Bis Februar: · Video · Fotos · Texte Danke")
}

@Test func twoNotesInOneSecondAreTwoNotes() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = NoteStore(library: library), now = Date(timeIntervalSince1970: 1_800_000_000)
    let first = try store.create(now: now), second = try store.create(now: now)
    #expect(first.id != second.id)
    #expect(store.all().count == 2)
    #expect(store.all().map(\.title) == ["", ""])
}

@Test func pinnedNotesComeFirst() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = NoteStore(library: library)
    let notes = try (0..<3).map { try store.create(now: Date(timeIntervalSince1970: 1_800_000_000 + Double($0) * 60)) }
    #expect(store.all().map(\.id) == notes.reversed().map(\.id))
    try store.pin(notes[0], true)
    #expect(store.all().map(\.id) == [notes[0].id, notes[2].id, notes[1].id])
    #expect(store.all()[0].isPinned)
    try store.pin(notes[0], false)
    #expect(store.all().filter(\.isPinned).isEmpty)
}

@Test func earlierVersionsAreKeptEveryTenMinutes() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = NoteStore(library: library), start = Date(timeIntervalSince1970: 1_800_000_000)
    let note = try store.create(now: start)
    try store.save(text("eins"), to: note, now: start)
    #expect(store.versions(of: note).isEmpty)  // the empty note before is no version
    try store.save(text("eins zwei"), to: note, now: start.addingTimeInterval(20))
    try store.save(text("eins zwei drei"), to: note, now: start.addingTimeInterval(60))
    #expect(store.versions(of: note).count == 1)
    try store.save(text("vier"), to: note, now: start.addingTimeInterval(700))
    let versions = store.versions(of: note)
    let texts = try versions.map { try store.content(of: $0).string }
    #expect(texts == ["eins zwei drei", "eins"])  // newest first
    try store.restore(versions[1], of: note, now: start.addingTimeInterval(710))
    #expect(try store.content(of: note).string == "eins")
    // What was there before the restore is not lost.
    let newest = try #require(store.versions(of: note).first)
    #expect(try store.content(of: newest).string == "vier")
    #expect(store.all().count == 1)  // versions are not notes
}

@Test func atMostFiftyVersionsAreKept() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = NoteStore(library: library), start = Date(timeIntervalSince1970: 1_800_000_000)
    let note = try store.create(now: start)
    for step in 0..<55 { try store.save(text("Stand \(step)"), to: note, now: start.addingTimeInterval(Double(step) * 700)) }
    let versions = store.versions(of: note)
    #expect(versions.count == 50)
    #expect(try store.content(of: versions[0]).string == "Stand 53")
}
