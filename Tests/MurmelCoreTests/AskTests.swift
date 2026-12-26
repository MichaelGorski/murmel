import Foundation
import Testing
@testable import MurmelCore

private let day = Date(timeIntervalSince1970: 1_800_000_000)
private func excerpt(_ name: String, _ text: String, days: Double = 0) -> Ask.Excerpt {
    .init(id: .meeting(name), title: name, date: day.addingTimeInterval(-days * 86_400), turn: 1, text: text)
}

private let library = [
    excerpt("Webseite", "Anna: Die Buchungsfunktion kostet 14.000 Euro."),
    excerpt("Urlaub", "Jonas: Wir fahren im Sommer nach Portugal.", days: 3),
    excerpt("Technik", "Petra: Der Server zieht im Februar um. Der Server ist alt.", days: 40),
    excerpt("Budget", "Anna: Das Budget steht noch nicht fest.", days: 1),
]

@Test func excerptsAreRankedByTheirWords() {
    #expect(Ask.rank(library, for: Ask.Query(words: ["Server", "Umzug"])).map(\.title) == ["Technik"])
    // Parts of long German words count, and so do endings.
    #expect(Ask.rank(library, for: Ask.Query(words: ["Buchung"])).map(\.title) == ["Webseite"])
    #expect(Ask.rank(library, for: Ask.Query(words: ["Budgets"])).map(\.title) == ["Budget"])
    #expect(Ask.rank(library, for: Ask.Query(words: ["Anna", "Euro"])).first?.title == "Webseite")
    #expect(Ask.rank(library, for: Ask.Query(words: ["Quantenphysik"])).isEmpty)
    // A title is found too.
    #expect(Ask.rank(library, for: Ask.Query(words: ["Urlaub"])).map(\.title) == ["Urlaub"])
}

@Test func aTimeInTheQuestionLimitsTheSearch() {
    let week = day.addingTimeInterval(-7 * 86_400)...day.addingTimeInterval(1)
    #expect(Ask.rank(library, for: Ask.Query(words: ["Server"], time: week)).isEmpty)
    // Only a time and no words: everything from then, the newest first.
    #expect(Ask.rank(library, for: Ask.Query(words: [], time: week)).map(\.title) == ["Webseite", "Budget", "Urlaub"])
}

@Test func onlyAsMuchAsTheModelCanRead() {
    let many = (0..<100).map { excerpt("\($0)", "Server " + String(repeating: "x ", count: 500)) }
    let chosen = Ask.rank(many, for: Ask.Query(words: ["Server"]), limit: 5_000)
    #expect(chosen.count == 4)
}

@Test func emptyWordsOfAQuestionDoNotCount() {
    #expect(Ask.words(in: "Was hat Anna über das Budget gesagt?") == ["anna", "budget"])
    #expect(Ask.words(in: "What did we decide about the server?") == ["decide", "server"])
}

@Test func aConversationIsCutIntoExcerpts() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let meeting = try Meeting.create(MeetingInfo(title: "Start", start: day), in: folder)
    let turns = (1...30).map { Turn(id: $0, speaker: $0 % 2, start: Double($0), end: Double($0) + 1, text: String(repeating: "Wort ", count: 40)) }
    let transcript = Transcript(speakers: [Speaker(id: 0, name: "Michael"), Speaker(id: 1, name: "Anna")], turns: turns)
    try meeting.save(transcript)
    try meeting.save(notes: "Fotos klären")
    try meeting.add(Summary(title: "Start", overview: "Es geht los."), transcript: transcript)
    let excerpts = Ask.excerpts(of: meeting)
    #expect(excerpts[0].turn == nil && excerpts[0].text.contains("Es geht los."))
    #expect(excerpts[1].text == "Fotos klären")
    let spoken = excerpts.dropFirst(2)
    #expect(spoken.first?.turn == 1)
    #expect(spoken.first?.text.hasPrefix("Anna: Wort") == true)
    #expect(spoken.allSatisfy { $0.text.count < 1_600 })
    // Nothing is left out.
    #expect(spoken.reduce(0) { $0 + $1.text.components(separatedBy: "Wort").count - 1 } == 1_200)
}

@Test func answersPointOnlyToWhatWasRead() throws {
    let text = #"{"found": true, "points": [{"text": "Es kostet 14.000 Euro.", "sources": [1, 9, 1]}, {"text": "", "sources": [1]}]}"#
    let answer = try Ask.parse(text, excerpts: library)
    #expect(answer.points.map(\.text) == ["Es kostet 14.000 Euro."])
    #expect(answer.points[0].sources.map(\.title) == ["Webseite"])
    #expect(try Ask.parse(#"{"found": false, "points": []}"#, excerpts: library).points.isEmpty)
}

@Test func timesOfTheModelAreChecked() throws {
    let berlin = try #require(TimeZone(identifier: "Europe/Berlin"))
    let query = try Ask.parseQuery(#"{"words": ["Server", "server", "Umzug"], "from": "2026-12-01", "to": "2026-12-24"}"#, question: "Was war mit dem Server?", timeZone: berlin)
    #expect(query.words == ["server", "umzug"])
    let time = try #require(query.time)
    #expect(time.contains(try Date("2026-12-24T20:00:00Z", strategy: .iso8601)))
    #expect(!time.contains(try Date("2026-12-25T10:00:00Z", strategy: .iso8601)))
    #expect(try Ask.parseQuery(#"{"words": [], "from": "", "to": ""}"#, question: "Server?", timeZone: berlin).time == nil)
    #expect(try Ask.parseQuery(#"{"words": [], "from": "2026-12-24", "to": "2026-12-01"}"#, question: "Server?", timeZone: berlin).time == nil)
}

@Test func questionsAreKept() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ListStore<Ask.Exchange>("questions.json", folder: folder)
    let exchange = Ask.Exchange(date: day, question: "Was?", place: "Everything", answer: try Ask.parse(#"{"found": true, "points": [{"text": "A", "sources": [2]}]}"#, excerpts: library))
    try store.save([exchange])
    #expect(try store.all() == [exchange])
}
