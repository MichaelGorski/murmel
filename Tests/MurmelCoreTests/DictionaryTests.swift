import Foundation
import Testing
@testable import MurmelCore

private let words = [
    WordEntry(word: "Zorvia"), WordEntry(wrong: "btw", word: "by the way"), WordEntry(wrong: "Sorvia", word: "Zorvia"),
    WordEntry(wrong: "new york", word: "NYC"), WordEntry(wrong: "new york city", word: "the city"), WordEntry(wrong: "$1", word: "\\0 $1"),
]

@Test(arguments: [
    ("Schick das an sorvia.", "Schick das an Zorvia."),
    ("Sorvias Sorvia-Team, Sorvia's", "Sorvias Zorvia-Team, Zorvia's"),  // whole words only
    ("I like New  York City and new york.", "I like the city and NYC."),  // the longest wins
    ("Btw, this is late, btw.", "By the way, this is late, by the way."),  // capital at the start of a sentence
    ("It costs $1 now", "It costs \\0 $1 now"),  // nothing is a pattern
])
func replacementsAreWholeWords(text: String, expected: String) {
    #expect(WordList.replace(in: text, with: words) == expected)
}

@Test func theFileKeepsCommentsAndOrder() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let list = WordList(folder: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("# Namen\nZorvia\nbtw -> by the way\nMfG → Mit freundlichen Grüßen\n".utf8).write(to: list.file)
    #expect(try list.entries() == [
        WordEntry(word: "Zorvia"), WordEntry(wrong: "btw", word: "by the way"), WordEntry(wrong: "MfG", word: "Mit freundlichen Grüßen"),
    ])
    try list.replace(WordEntry(word: "Zorvia"), with: WordEntry(word: "Zorvia GmbH"))
    try list.remove([WordEntry(wrong: "btw", word: "by the way")])
    try list.add([WordEntry(word: "Kubernetes"), WordEntry(word: "Zorvia GmbH"), WordEntry(word: " ")])
    #expect(try String(contentsOf: list.file, encoding: .utf8) == "# Namen\nZorvia GmbH\nMfG → Mit freundlichen Grüßen\nKubernetes\n")
}

@Test func spellingsForTheModelAreNamesAndNotAbbreviations() {
    // "by the way" is no spelling that has to be known; "Zorvia" is.
    #expect(WordList.spellings(words.prefix(4) + [WordEntry(wrong: "cube net ease", word: "Kubernetes")]) == ["Zorvia", "Kubernetes"])
}

@Test func tablesAreImported() {
    let table = "\u{FEFF}Zorvia\r\nbtw,by the way\n\"Müller, Söhne\"\n\"sagt \"\"hallo\"\"\",gruß\n\n,\nZorvia\n"
    #expect(WordList.parse(table: table) == [
        WordEntry(word: "Zorvia"), WordEntry(wrong: "btw", word: "by the way"), WordEntry(word: "Müller, Söhne"),
        WordEntry(wrong: "sagt \"hallo\"", word: "gruß"),
    ])
}

/// A German Excel separates with semicolons, other programs with tabs.
@Test func aCommaInACellIsNotTheEndOfIt() {
    #expect(Snippet.parse(table: "Adresse;Hauptstraße 1, 10115 Berlin\nGruß;Viele Grüße, Anna").map(\.text) == ["Hauptstraße 1, 10115 Berlin", "Viele Grüße, Anna"])
    #expect(WordList.parse(table: "Müller, Meier;Müller-Meier") == [WordEntry(wrong: "Müller, Meier", word: "Müller-Meier")])
    #expect(Snippet.parse(table: "Adresse\tHauptstraße 1; Hof, Berlin").map(\.text) == ["Hauptstraße 1; Hof, Berlin"])
    #expect(Snippet.parse(table: "a,eins\nb,\"zwei; drei\"\nc,vier; fünf\nd,sechs").map(\.text) == ["eins", "zwei; drei", "vier; fünf", "sechs"])
}

@Test func aNameKeepsItsSmallFirstLetter() {
    let words = [WordEntry(wrong: "eifon", word: "iPhone"), WordEntry(wrong: "btw", word: "by the way")]
    #expect(WordList.replace(in: "Eifon ist da. Btw, eifon.", with: words) == "iPhone ist da. By the way, iPhone.")
}

@Test func correctionsTeachNewNames() {
    let known: Set = ["dein", "mein", "schick", "das", "angebot", "an", "karl", "ist", "da", "wie", "boa", "bis", "morgen", "heute"]
    func learned(_ old: String, _ new: String) -> [WordEntry] {
        Corrections.learn(from: old, to: new) { known.contains($0.lowercased()) }
    }
    #expect(learned("Schick das Angebot an Sorvia.", "Schick das Angebot an Zorvia.") == [WordEntry(wrong: "Sorvia", word: "Zorvia")])
    #expect(learned("Schick das an sor via bis morgen", "Schick das an Zorvia bis morgen") == [WordEntry(wrong: "sor via", word: "Zorvia")])
    // A word that exists may be right the next time, so it is not replaced everywhere.
    #expect(learned("Karl ist da", "Kharl ist da") == [WordEntry(word: "Kharl")])
    // Another word, another meaning, a rewritten sentence: nothing to learn.
    #expect(learned("dein Angebot", "mein Angebot") == [])
    #expect(learned("bis morgen", "bis heute") == [])
    #expect(learned("Schick das Angebot", "Xyzzy plugh") == [])
    #expect(learned("das ist da.", "das ist da!") == [])
    #expect(learned("version 2", "version 25x") == [])
}
