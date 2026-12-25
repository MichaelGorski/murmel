import Foundation
import Testing
@testable import MurmelCore

private let transcript = Transcript(
    speakers: [Speaker(id: 0, name: "Michael"), Speaker(id: 1, guess: NameGuess(name: "Anna", source: .introduction))],
    turns: [
        Turn(id: 1, speaker: 0, start: 0, end: 5, text: "Wir haben 14.000 Euro und sechs Tage."),
        Turn(id: 2, speaker: 1, start: 5, end: 9, text: "Dann starten wir am sechzehnten Februar, sagt auch Petra."),
    ])

@Test func summaryPointsNeedASource() {
    var summary = Summary(title: "T", overview: "O")
    summary.decisions = [.init(text: "Start im Februar", turns: [2, 2, 99]), .init(text: "Erfunden", turns: [99])]
    summary.topics = [.init(title: "Leer", points: [.init(text: "x", turns: [])])]
    summary.tasks = [
        .init(person: "Petra", due: "", point: .init(text: "Anrufen", turns: [2])),
        .init(person: "Klaus", due: "", point: .init(text: "Schreiben", turns: [1])),
    ]
    let checked = Summarizer.checked(summary, against: transcript)
    #expect(checked.decisions == [.init(text: "Start im Februar", turns: [2])])
    #expect(checked.topics.isEmpty)
    #expect(checked.tasks.map(\.person) == ["Petra", ""])
}

@Test(arguments: [
    ("Budget 14,000 Euro in 6 Tagen", nil), ("Start am 16. Februar", nil), ("Um 6:00 Uhr", nil), ("Budget 15.000 Euro", ["15000"]), ("Am 3. Mai", ["3", "Mai"]),
] as [(String, [String]?)])
func inventedNumbersAreMarked(text: String, doubtful: [String]?) {
    let summary = Summary(title: "T", overview: "O", decisions: [.init(text: text, turns: [1])])
    #expect(Summarizer.checked(summary, against: transcript).decisions[0].doubtful == doubtful)
}

@Test func factsMustBeSaidNearTheirSource() {
    var turns = transcript.turns
    for id in 3...20 { turns.append(Turn(id: id, speaker: 0, start: Double(id) * 10, end: Double(id) * 10 + 5, text: "Weiter im Text.")) }
    turns.append(Turn(id: 21, speaker: 1, start: 300, end: 305, text: "Ich melde mich am Freitag."))
    let long = Transcript(speakers: transcript.speakers, turns: turns)
    let summary = Summary(
        title: "Start", overview: "Beschlossen am Montag, 14.000 Euro.",
        tasks: [
            .init(person: "Anna", due: "Freitag.", point: .init(text: "Sich melden", turns: [21])),
            .init(person: "Anna", due: "Freitag", point: .init(text: "Sich melden", turns: [10])),
        ],
        topics: [.init(title: "Geld", points: [.init(text: "14.000 Euro", turns: [2]), .init(text: "14.000 Euro", turns: [15])])])
    let checked = Summarizer.checked(summary, against: long)
    #expect(checked.doubtful == ["Montag"])
    #expect(checked.tasks.map(\.point.doubtful) == [nil, ["Freitag"]])
    #expect(checked.tasks[0].due == "Freitag")
    #expect(checked.topics[0].points.map(\.doubtful) == [nil, ["14000"]])
}

@Test func guessedNamesStayMarked() {
    let summary = Summary(title: "T", overview: "Das ist es.", tasks: [
        .init(person: "Anna", due: "", point: .init(text: "Anrufen", turns: [2])), .init(person: "Michael", due: "", point: .init(text: "Warten", turns: [1])),
    ])
    let text = summary.markdown(transcript)
    #expect(text.contains("**Anna?:** Anrufen") && text.contains("**Michael:** Warten") && text.contains("Noch nicht bestätigte Namen: Anna\n"))
}

@Test func languageFollowsTheConversation() {
    #expect(Summarizer.language(of: transcript) == "German")
    let english = Transcript(speakers: [], turns: [Turn(id: 1, speaker: 0, start: 0, end: 1, text: "Let us ship the new release on Monday.")])
    #expect(Summarizer.language(of: english) == "English")
}

@Test func aNameReplacesAPronounOnlyWhenNothingElseChanges() {
    #expect(Summarizer.hasPronoun("Jonas sagt, er kommt.") && Summarizer.hasPronoun("Tom said he has a fix."))
    #expect(!Summarizer.hasPronoun("Der Termin steht. The theme is there."))
    func isSafe(_ text: String, _ old: String) -> Bool { Summarizer.differs(text, from: old, onlyBy: ["Jonas", "Priya", "Anna"]) }
    #expect(isSafe("Jonas sagt, Jonas schätzt 6 Tage.", "Jonas sagt, er schätzt 6 Tage."))
    #expect(isSafe("Priya sends Priya's texts.", "Priya sends her texts."))
    #expect(!isSafe("Jonas sagt, Jonas schätzt 8 Tage.", "Jonas sagt, er schätzt 6 Tage."))
    #expect(!isSafe("Jonas kommt am Freitag zum Termin.", "Er kommt am Freitag nicht zum Termin."))
    #expect(!isSafe("Anna hilft Jonas, sagt Anna.", "Jonas hilft Anna, sagt sie."))
}
