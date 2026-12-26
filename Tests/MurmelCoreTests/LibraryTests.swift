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
    #expect(log.all().isEmpty)
    let first = Dictation(date: Date(timeIntervalSince1970: 1), app: "Mail", raw: "ähm ja", text: "Ja\nund nein.")
    let second = Dictation(date: Date(timeIntervalSince1970: 2), app: nil, raw: "b", text: "b")
    try log.add(first)
    let handle = try FileHandle(forWritingTo: folder.appending(path: "dictations.jsonl"))
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"date\":".utf8))
    try handle.close()
    try log.add(second)
    #expect(log.all() == [second, first])
}

@Test func dictionaryIgnoresCommentsAndKeepsEdits() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let list = WordList(folder: folder)
    try list.createIfMissing()
    #expect(list.words().isEmpty)
    try Data("# Namen\n  Zorvia \n\nKubernetes\n".utf8).write(to: list.file)
    try list.createIfMissing()
    #expect(list.words() == ["Zorvia", "Kubernetes"])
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
    #expect(log.all().map(\.text) == ["zwei", "richtig"])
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
    #expect(log.all().map(\.text) == ["bleibt"])
    #expect(try !String(contentsOf: folder.appending(path: "dictations.jsonl"), encoding: .utf8).contains("geheim"))
    #expect(sounds.all().isEmpty)
}

@Test func oldLinesWithoutTheNewFieldsAreRead() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(#"{"app":"Mail","date":"2026-12-25T10:00:00Z","raw":"a","text":"A"}"#.utf8).write(to: folder.appending(path: "dictations.jsonl"))
    let old = try #require(DictationLog(folder: folder).all().first)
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

@Test func soundsAreKeptForTheChosenTime() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let sounds = DictationSounds(folder: folder), now = Date(timeIntervalSince1970: 1_800_000_000)
    let old = now.addingTimeInterval(-15 * 86_400), young = now.addingTimeInterval(-13 * 86_400)
    for date in [old, young] { try sounds.save([Float](repeating: 0.1, count: 16_000), for: date) }
    // A file somebody put there is not ours.
    try Data().write(to: folder.appending(path: "Dictations/own.m4a"))
    sounds.removeOlder(than: 14, now: now)
    #expect(sounds.all() == [young])
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: "Dictations/own.m4a").path))
}
