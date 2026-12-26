import Foundation
import Testing
@testable import MurmelCore

@Test func transformsStartWithTheBuiltInOnes() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(try Transform.all(in: folder) == Transform.builtIn)
    var own = Transform.builtIn
    own.append(Transform(name: "Höflicher", detail: "", prompt: "Schreib es höflicher."))
    try Transform.save(own, in: folder)
    #expect(try Transform.all(in: folder) == own)
    // Somebody who deletes all of them wants none.
    try Transform.save([], in: folder)
    #expect(try Transform.all(in: folder).isEmpty)
}

@Test(arguments: [
    ("Hallo Anna", "Hello Anna", "Hello Anna"),
    ("  Hallo\n", "Hello", "  Hello\n"),  // the selection keeps its edges
    ("Hallo", "<text>\nHello\n</text>", "Hello"),
    ("Hallo", "\"Hello\"", "Hello"),
    ("\"Hallo\"", "\"Hello\"", "\"Hello\""),  // these quotes were there before
    ("Hallo", "```\nHello\n```", "Hello"),
    ("Hallo", "Here is the text:\n\nHello", "Hello"),
    ("Hallo", "Hier ist die überarbeitete Version:\nServus", "Servus"),
    ("Hallo", "Here is the plan:\n- a", "Here is the plan:\n- a"),  // may be the text itself
])
func answersAreUnwrapped(text: String, answer: String, expected: String) {
    #expect(Rewriter.unwrapped(answer, for: text) == expected)
}

@Test func changesAreShownWordByWord() {
    #expect(TextChange.between("Das ist ein sehr guter Text.", "Das ist ein guter, kurzer Text.") == [
        .same("Das ist ein "), .removed("sehr guter "), .added("guter, kurzer "), .same("Text."),
    ])
    #expect(TextChange.between("gleich", "gleich") == [.same("gleich")])
    #expect(TextChange.between("", "neu") == [.added("neu")])
    let old = "Eine Zeile\n\nund noch eine", new = "Eine Zeile\nund mehr"
    let changes = TextChange.between(old, new)
    #expect(changes.compactMap { if case .added = $0 { nil } else { $0.text } }.joined() == old)
    #expect(changes.compactMap { if case .removed = $0 { nil } else { $0.text } }.joined() == new)
}

@Test func theModelIsToldWhatItMustKeep() {
    #expect(Rewriter.keeping("kannst du das mal checken und dann nochmal laufen lassen").contains("German") )
    #expect(Rewriter.keeping("kannst du das mal checken und dann nochmal laufen lassen").contains("keep du"))
    #expect(Rewriter.keeping("Ich wollte Ihnen nur kurz schreiben, dass die Lieferung später kommt.").contains("keep Sie"))
    let english = Rewriter.keeping("Please send me the invoice by Thursday.")
    #expect(english.contains("English") && !english.contains("keep"))
}
