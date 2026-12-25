import Foundation
import Testing
@testable import MurmelCore

private let transcript = Transcript(
    speakers: [Speaker(id: 0, name: "Tom"), Speaker(id: 1, guess: NameGuess(name: "Anna", source: .voice))],
    turns: [
        Turn(id: 1, speaker: 0, start: 0, end: 1, text: "Guten Morgen."), Turn(id: 2, speaker: 0, start: 4, end: 5, text: "Alle da?"),
        Turn(id: 3, speaker: 1, start: 6, end: 7, text: "Ja."),
    ])

@Test func aSummaryIsCopiedAsAWholeAndInParts() throws {
    let summary = Summary(
        title: "Start", overview: "Das Budget ist <klar>.", decisions: [.init(text: "A & B", turns: [1]), .init(text: "C", turns: [2])],
        tasks: [.init(person: "Anna", due: "Freitag", point: .init(text: "Texte liefern", turns: [3]))])
    #expect(summary.text(transcript).plain == """
        Start

        Das Budget ist <klar>.

        Entscheidungen

        - A & B
        - C

        Aufgaben

        - Anna?: Texte liefern (Freitag)
        """)
    let sections = summary.sections(transcript)
    #expect(sections.map(\.title) == ["Entscheidungen", "Aufgaben"])
    #expect(sections[1].text.html == "<meta charset=\"utf-8\"><h3>Aufgaben</h3><ul><li><b>Anna?:</b> Texte liefern (Freitag)</li></ul>")
    #expect(summary.text(transcript).html.contains("<p>Das Budget ist &lt;klar&gt;.</p>"))
}

@Test func aConversationIsCopiedWithOneParagraphPerSpeaker() {
    #expect(transcript.text.plain == "Tom: Guten Morgen. Alle da?\n\nAnna?: Ja.")
}
