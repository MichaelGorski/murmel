import Foundation
import Testing
@testable import MurmelCore

private let meeting = EntryID.meeting("2026-12-25 23-20 App/Design"), dictation = EntryID.dictation(Date(timeIntervalSince1970: 1_797_930_000))

@Test func anEntryIsInOneProjectAtMost() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = ProjectStore(library: library)
    #expect(store.all().isEmpty)
    let website = try store.create("Website"), app = try store.create("App")
    #expect(store.all().map(\.name) == ["App", "Website"] && website.color != app.color)

    try store.move([meeting, dictation], to: website)
    try store.move([meeting, dictation], to: website)
    #expect(store.all().map(\.items) == [[], [meeting, dictation]])
    try store.move([meeting], to: app)
    #expect(store.all().map(\.items) == [[meeting], [dictation]])
    try store.move([meeting, dictation], to: nil)
    #expect(store.all().map(\.items) == [[], []])
}

@Test func aProjectKeepsItsEntriesWhenItChanges() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = ProjectStore(library: library)
    let old = try store.create("  Kunde: A/B ")
    #expect(old.name == "Kunde- A-B")
    try store.move([dictation], to: old)
    try store.set(.pink, for: old)
    try store.rename(old, to: "kunde- a-b")
    let new = try #require(store.all().first)
    #expect(new.name == "kunde- a-b" && new.id == old.id && new.color == .pink && new.items == [dictation])
    // An empty name changes nothing, and a name that is taken gets a number.
    try store.rename(new, to: " ")
    try store.create("Release 2.0")
    #expect(try store.create("Release 2.0").name == "Release 2.0 2")
    #expect(store.all().map(\.name) == ["kunde- a-b", "Release 2.0", "Release 2.0 2"])
}

@Test func entriesOfALaterVersionAreNotLost() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = ProjectStore(library: library)
    let project = try store.create("A")
    let file = project.folder.appending(path: "project.json")
    let text = try String(contentsOf: file, encoding: .utf8).replacing(/"items" : \[\s*\]/, with: #""items" : ["board/x"]"#)
    try Data(text.utf8).write(to: file)
    try store.move([dictation], to: project)
    #expect(store.all().first?.items == [dictation])
    #expect(try String(contentsOf: file, encoding: .utf8).contains("board/x"))
    // A damaged file is reported and never written over.
    try Data("{".utf8).write(to: file)
    #expect(throws: ProjectStore.Failure.self) { try store.move([meeting], to: project) }
    #expect(try Data(contentsOf: file) == Data("{".utf8))
}

@Test func filesAreCopiedInAndMovedBetweenProjects() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = ProjectStore(library: library)
    let first = try store.create("A"), second = try store.create("B")
    let original = library.appending(path: "Bild.png")
    try Data([1]).write(to: original)
    let copy = try store.add(original, to: first)
    #expect(FileManager.default.fileExists(atPath: original.path))
    #expect(try store.add(original, to: first).lastPathComponent == "Bild 2.png")
    #expect(try store.add(copy, to: first) == copy)

    try store.add(copy, to: second)
    try store.add(Data([2]), named: "project.json", to: second)
    #expect(store.files(of: first).map(\.lastPathComponent) == ["Bild 2.png"])
    #expect(Set(store.files(of: second).map(\.lastPathComponent)) == ["Bild.png", "project 2.json"])
    #expect(store.all().count == 2)
}

@Test func aDictationHasTheSameIdentityAfterARestart() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let dictation = Dictation(date: Date(timeIntervalSince1970: 1_797_930_000.75), app: nil, raw: "a", text: "a")
    try DictationLog(folder: folder).add(dictation)
    #expect(try DictationLog(folder: folder).all().first?.id == dictation.id)
}

@Test func whatHappensInTheFinderDoesNoHarm() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let store = ProjectStore(library: library)
    let project = try store.create("A")
    try store.move([meeting], to: project)
    // A duplicated folder has the same id.
    try FileManager.default.copyItem(at: project.folder, to: store.folder.appending(path: "A copy"))
    #expect(store.all().map(\.name) == ["A", "A copy"] && store.all().map(\.items) == [[meeting], []])
    #expect(Set(store.all().map(\.id)).count == 2 && store.all() == store.all())

    // The list of a project is not a file to move, and nothing can contain itself.
    let copy = store.all()[1]
    try store.add(project.folder.appending(path: "project.json"), to: copy)
    #expect(store.all().count == 2 && store.files(of: copy).isEmpty)
    #expect(throws: ProjectStore.Failure.self) { try store.add(library, to: project) }
    #expect(throws: ProjectStore.Failure.self) { try store.add(project.folder, to: project) }

    try Data("{".utf8).write(to: copy.folder.appending(path: "project.json"))
    #expect(store.all().map(\.name) == ["A"] && store.damaged() == ["A copy"])
}
