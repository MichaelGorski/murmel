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

@Test(arguments: [
    ("Was habe ich gestern diktiert?", "2026-12-23", "2026-12-23"),
    ("What did I dictate today?", "2026-12-24", "2026-12-24"),
    ("Was war vorgestern los?", "2026-12-22", "2026-12-22"),
    ("Was haben wir letzte Woche besprochen?", "2026-12-14", "2026-12-20"),
    ("What did we decide this week?", "2026-12-21", "2026-12-27"),
    ("Was kam im letzten Monat dazu?", "2026-11-01", "2026-11-30"),
    ("Worum ging es im November?", "2026-11-01", "2026-11-30"),
    ("What did Tom say in January?", "2026-01-01", "2026-01-31"),
    ("Was war am 3. Dezember?", "2026-12-03", "2026-12-03"),
    ("What happened on December 3?", "2026-12-03", "2026-12-03"),
    ("Was war am Montag?", "2026-12-21", "2026-12-21"),
    ("Was war am Donnerstag?", "2026-12-17", "2026-12-17"),  // today is a Thursday, so the last one is meant
    ("Was haben wir in den letzten drei Tagen gemacht?", "2026-12-22", "2026-12-24"),
    ("What did I note in the last 2 weeks?", "2026-12-11", "2026-12-24"),
])
func aTimeInTheQuestionIsUnderstood(question: String, from: String, to: String) throws {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
    let time = try #require(Ask.time(in: question, now: try Date("2026-12-24T17:00:00Z", strategy: .iso8601), calendar: calendar))
    let style = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
    #expect(time.lowerBound.formatted(style) == from)
    #expect(time.upperBound.formatted(style) == to)
}

@Test(arguments: [
    "Was sollte Jonas bis Freitag machen?", "Who writes the release notes by Friday?", "Wo steht der Router?", "May I ask who pays?",
    "Wann ist der 4. März?", "Bis wann im März liefern wir?",
])
func aDateThatIsTheSubjectDoesNotLimitTheSearch(question: String) throws {
    // On 24 December the coming March lies ahead, and nobody has said anything there yet.
    #expect(Ask.time(in: question, now: try Date("2026-12-24T17:00:00Z", strategy: .iso8601), calendar: Calendar(identifier: .iso8601)) == nil)
}

@Test func theModelOnlyAddsWords() throws {
    #expect(try Ask.words(#"{"words": ["Server", "server", "Umzug", "das"]}"#, question: "Was war mit dem Server?") == ["server", "umzug"])
}

@Test func questionsAreKept() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ListStore<Ask.Exchange>("questions.json", folder: folder)
    let exchange = Ask.Exchange(date: day, question: "Was?", place: "Everything", answer: try Ask.parse(#"{"found": true, "points": [{"text": "A", "sources": [2]}]}"#, excerpts: library))
    try store.save([exchange])
    #expect(try store.all() == [exchange])
}

@Test func aLongNoteIsReadInPieces() {
    let text = "Einkauf\n\n" + (1...120).map { "Satz Nummer \($0) steht in dieser Notiz." }.joined(separator: " ")
    let pieces = Ask.excerpts(of: text, id: .note("a"), title: "Einkauf", date: day)
    #expect(pieces.count > 2)
    let longest = pieces.map(\.text.count).max() ?? 0
    #expect(longest < 1_700)
    #expect(pieces[0].text.hasPrefix("Einkauf\nSatz Nummer 1 "))
    #expect(pieces.last?.text.hasSuffix("Nummer 120 steht in dieser Notiz.") == true)
    #expect(Ask.excerpts(of: "  ", id: .note("a"), title: "", date: day).isEmpty)
}

@Test func aStrangeTimeDoesNotCrash() {
    #expect(Ask.time(in: "Was war in den letzten 0 Tagen?") != nil)
}

@Test func aLongPieceDoesNotHideTheOthers() {
    func excerpt(_ text: String) -> Ask.Excerpt { Ask.Excerpt(id: .note("a"), title: "", date: .distantPast, text: text) }
    let long = excerpt(String(repeating: "Budget ", count: 3_000)), short = excerpt("Das Budget steht.")
    #expect(Ask.rank([long, short], for: .init(words: ["budget"])) == [short])
}
