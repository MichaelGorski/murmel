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
    ("Budget 14,000 Euro in 6 Tagen", nil), ("Start am 16. Februar", nil), ("Budget 15.000 Euro", ["15000"]), ("Am 3. Mai", ["3"]),
] as [(String, [String]?)])
func inventedNumbersAreMarked(text: String, doubtful: [String]?) {
    let summary = Summary(title: "T", overview: "O", decisions: [.init(text: text, turns: [1])])
    #expect(Summarizer.checked(summary, against: transcript).decisions[0].doubtful == doubtful)
}

@Test func languageFollowsTheConversation() {
    #expect(Summarizer.language(of: transcript) == "German")
    let english = Transcript(speakers: [], turns: [Turn(id: 1, speaker: 0, start: 0, end: 1, text: "Let us ship the new release on Monday.")])
    #expect(Summarizer.language(of: english) == "English")
}
