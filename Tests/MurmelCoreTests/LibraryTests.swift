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
    try handle.write(contentsOf: Data("{\"date\":\n".utf8))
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
