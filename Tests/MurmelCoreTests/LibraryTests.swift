import Foundation
import Testing
@testable import MurmelCore

func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "murmel-\(UUID().uuidString)", directoryHint: .isDirectory)
}

@Test func dictationsAreAddedAndDamagedLinesSkipped() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = DictationLog(folder: folder)
    #expect(try log.all().isEmpty)
    let first = Dictation(date: Date(timeIntervalSince1970: 1), app: "Mail", raw: "ähm ja", text: "Ja\nund nein.")
    let second = Dictation(date: Date(timeIntervalSince1970: 2), app: nil, raw: "b", text: "b")
    try log.add(first)
    let handle = try FileHandle(forWritingTo: folder.appending(path: "dictations.jsonl"))
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"date\":".utf8))
    try handle.close()
    try log.add(second)
    #expect(try log.all() == [second, first])
}

private func dictation(_ seconds: TimeInterval, _ text: String) -> Dictation {
    Dictation(date: Date(timeIntervalSince1970: seconds), app: "Mail", raw: text, text: text)
}

@Test func aLaterLineReplacesTheDictationOfTheSameMoment() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = DictationLog(folder: folder)
    try log.add(dictation(1, "falsch"))
    try log.add(dictation(2, "zwei"))
    try log.add(dictation(1, "richtig"))
    #expect(try log.all().map(\.text) == ["zwei", "richtig"])
}

@Test func deletingADictationLeavesNothingInTheFile() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = DictationLog(folder: folder), sounds = DictationSounds(folder: folder)
    try log.add(dictation(1, "geheim"))
    try log.add(dictation(2, "bleibt"))
    try log.add(dictation(1, "geheim, korrigiert"))
    try sounds.save([Float](repeating: 0.1, count: 16_000), for: Date(timeIntervalSince1970: 1))
    try log.remove(Date(timeIntervalSince1970: 1))
    try sounds.remove(Date(timeIntervalSince1970: 1))
    #expect(try log.all().map(\.text) == ["bleibt"])
    #expect(try !String(contentsOf: folder.appending(path: "dictations.jsonl"), encoding: .utf8).contains("geheim"))
    #expect(sounds.all().isEmpty)
}

@Test func oldLinesWithoutTheNewFieldsAreRead() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(#"{"app":"Mail","date":"2026-12-25T10:00:00Z","raw":"a","text":"A"}"#.utf8).write(to: folder.appending(path: "dictations.jsonl"))
    let old = try #require(try DictationLog(folder: folder).all().first)
    #expect(old.seconds == nil && old.state == nil && old.wordCount == 1)
}

@Test func theSoundOfADictationComesBackUnchanged() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let sounds = DictationSounds(folder: folder), date = Date(timeIntervalSince1970: 1_800_000_000)
    let tone = (0..<32_000).map { 0.3 * sin(2 * .pi * 440 * Float($0) / 16_000) }
    try sounds.save(tone, for: date)
    let back = try sounds.samples(for: date)
    #expect(abs(back.count - tone.count) < 1_600)
    #expect(Loudness.containsSpeech(back))
    #expect(sounds.all() == [date])
}

@Test func foreignFilesAreNotSounds() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let sounds = DictationSounds(folder: folder), date = Date(timeIntervalSince1970: 1_800_000_000)
    try sounds.save([Float](repeating: 0.1, count: 16_000), for: date)
    try Data().write(to: folder.appending(path: "Dictations/own.m4a"))
    #expect(sounds.all() == [date])
    try sounds.remove(date)
    #expect(sounds.all().isEmpty)
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: "Dictations/own.m4a").path))
}

@Test func theWholeLogCanBeRemoved() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = DictationLog(folder: folder), dictation = Dictation(date: Date(timeIntervalSince1970: 1_800_000_000), app: nil, raw: "a", text: "a")
    // Nothing to remove is not a mistake.
    try log.removeAll()
    try log.add(dictation)
    try log.removeAll()
    #expect(try log.all().isEmpty)
    try log.add(dictation)
    #expect(try log.all() == [dictation])
}

/// A typing mistake, another encoding or a file that iCloud has not loaded yet: nobody has seen what is in it.
@Test func aFileThatCannotBeReadIsNeverReplaced() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder.appending(path: "Notes"), withIntermediateDirectories: true)
    let damaged = Data("[{\"trigger\": \"Müller\",".data(using: .isoLatin1)!)
    let names = ["dictionary.txt", "snippets.json", "transforms.json", "styles.json", "shortcuts.json", "questions.json", "Notes/pinned.json"]
    for name in names { try damaged.write(to: folder.appending(path: name)) }

    let words = WordList(folder: folder)
    #expect(throws: UnreadableFile.self) { try words.entries() }
    #expect(throws: UnreadableFile.self) { try words.add([WordEntry(word: "Neu")]) }
    #expect(throws: UnreadableFile.self) { try words.remove([WordEntry(word: "Neu")]) }
    #expect(throws: UnreadableFile.self) { try SnippetStore(folder: folder).save([Snippet(trigger: "a", text: "b")]) }
    #expect(throws: UnreadableFile.self) { try Transform.save(Transform.builtIn, in: folder) }
    #expect(throws: UnreadableFile.self) { try StyleSettings().save(to: folder) }
    #expect(throws: UnreadableFile.self) { try Shortcuts().save(to: folder) }
    #expect(throws: UnreadableFile.self) { try ListStore<String>("questions.json", folder: folder).save([]) }
    let notes = NoteStore(library: folder), note = try notes.create()
    #expect(throws: UnreadableFile.self) { try notes.pin(note, true) }
    for name in names { #expect(try Data(contentsOf: folder.appending(path: name)) == damaged) }
}

@Test func aLogThatCannotBeOpenedIsNotEmptied() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = DictationLog(folder: folder), file = folder.appending(path: "dictations.jsonl"), entry = Dictation(date: Date(timeIntervalSince1970: 10), app: nil, raw: "a", text: "a")
    try log.add(entry)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    #expect(throws: UnreadableFile.self) { try log.all() }
    #expect(throws: UnreadableFile.self) { try log.remove(Date(timeIntervalSince1970: 99)) }
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    #expect(try log.all() == [entry])
}
