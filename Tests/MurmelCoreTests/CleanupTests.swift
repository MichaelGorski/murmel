import Foundation
import Testing
@testable import MurmelCore

@Test(arguments: [
    // Fillers and self-corrections may go, and spoken numbers may become digits.
    ("Ähm, das Treffen ist am Dienstag, nein, am Donnerstag.", "Das Treffen ist am Donnerstag."),
    ("Dienstag, nein, Mittwoch, nein, warte, doch lieber Donnerstag", "Donnerstag"),
    ("eins zwei drei vier fünf sechs", "1 2 3 4 5 6"),
    ("schick das an den web server", "Schick das an den Webserver."),
])
func keepsCleanedText(raw: String, answer: String) {
    #expect(Cleanup.checked("\n\(answer) ", against: raw) == answer)
}

@Test(arguments: [
    ("Schreib bitte eine E-Mail an Thomas.", ""),
    ("what is the capital of france", "Paris."),
    ("Kannst du das bitte bis morgen prüfen?", "Can you please check that by tomorrow?"),
    ("write a poem about cats", "Soft paws at night, a whisker in the light"),
    (Array(repeating: "Wir liefern am Montag.", count: 10).joined(separator: " "), "Wir liefern am Montag."),
])
func fallsBackToTheRawText(raw: String, answer: String) {
    #expect(Cleanup.checked(answer, against: raw) == raw)
}

@Test func splitsLongTextAtSentenceEnds() {
    #expect(Cleanup.parts(of: "Eins zwei. Drei vier! Fünf sechs?", limit: 4) == ["Eins zwei. Drei vier!", "Fünf sechs?"])
    #expect(Cleanup.parts(of: "").isEmpty)
}

@Test func ownSpellingsAreNotForeignWords() {
    #expect(Cleanup.checked("Zorvia Kubernetes", against: "sorvia kubernetis", words: ["Zorvia", "Kubernetes"]) == "Zorvia Kubernetes")
}
