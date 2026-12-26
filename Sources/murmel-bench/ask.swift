import Foundation
import MurmelCore

private struct Cases: Decodable {
    struct Entry: Decodable { let date: String; let title: String?; let text: String }
    struct Question: Decodable {
        let id, ask: String
        let must: [String]
        let never: [String]?
        /// Where the answer stands; nil when the library does not say it.
        let source: String?
    }
    let dictations, notes: [Entry]
    let questions: [Question]
}

/// Asks the test meetings, some dictations and a note, as on 24 February 2027.
func benchAsk(_ model: URL, _ fixtures: URL) async throws {
    let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: fixtures.appending(path: "ask-cases.json")))
    var excerpts: [Ask.Excerpt] = []
    let library = FileManager.default.temporaryDirectory.appending(path: "bench-\(UUID())", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: library) }
    for name in ["meeting", "meeting-en"] {
        let (transcript, info) = try readScript(fixtures.appending(path: name))
        let meeting = try Meeting.create(MeetingInfo(title: name, start: info.start), in: library)
        try meeting.save(transcript)
        excerpts += Ask.excerpts(of: meeting)
    }
    for entry in cases.dictations {
        let date = try Date(entry.date, strategy: .iso8601)
        excerpts.append(.init(id: .dictation(date), title: "dictation", date: date, text: entry.text))
    }
    for entry in cases.notes {
        excerpts.append(.init(id: .note("n"), title: "note", date: try Date(entry.date, strategy: .iso8601), text: entry.text))
    }
    let now = try Date("2027-02-24T17:00:00Z", strategy: .iso8601), clock = ContinuousClock()
    let engine = try TextEngine(model, contextTokens: Ask.contextTokens)
    var passed = 0
    for question in cases.questions {
        let start = clock.now
        let query = await Ask.query(for: question.ask, now: now, engine: engine)
        let searched = clock.now - start
        let found = Ask.rank(excerpts, for: query)
        let answer = try await Ask.answer(question.ask, from: found, now: now, engine: engine)
        let missing = question.must.filter { !$0.split(separator: "|").contains { answer.text.localizedCaseInsensitiveContains($0) } }
        let wrong = (question.never ?? []).filter { answer.text.localizedCaseInsensitiveContains($0) }
        let sources = Set(answer.points.flatMap(\.sources).map(\.title))
        let ok = missing.isEmpty && wrong.isEmpty && (question.source.map(sources.contains) ?? answer.points.isEmpty)
        if ok { passed += 1 }
        print("""
            \(ok ? "PASS" : "FAIL") \(question.id) \(clock.now - start) (search \(searched)): \(question.ask)
              words \(query.words) \(query.time.map { "\($0.lowerBound) to \($0.upperBound)" } ?? ""), \(found.count) of \(excerpts.count) excerpts
              \(answer.points.isEmpty ? "nothing found" : answer.text.replacing("\n\n", with: "\n  ")) \(sources)
            """)
        if !ok { print("  missing \(missing), wrong \(wrong)") }
    }
    print("passed \(passed)/\(cases.questions.count)")
}
