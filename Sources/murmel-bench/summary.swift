import Foundation
import MurmelCore

private struct Script: Decodable {
    let start: String
    let me: String
    let notes: String
    let lines: [[String]]
}

private struct Facts: Decodable {
    struct Task: Decodable { let person, text, due: String }
    let names: [String: String]
    /// Each entry must appear; `|` separates accepted spellings.
    let decisions, questions, anywhere, notDecisions: [String]
    let never: [String]?
    let tasks: [Task]
}

func readScript(_ folder: URL) throws -> (transcript: Transcript, info: (start: Date, notes: String, people: [String])) {
    let script = try JSONDecoder().decode(Script.self, from: Data(contentsOf: folder.appending(path: "script.json")))
    var people = [script.me]
    for line in script.lines where !people.contains(line[0]) { people.append(line[0]) }
    let transcript = Transcript(
        speakers: people.indices.map { Speaker(id: $0, name: $0 == 0 ? script.me : nil) },
        turns: script.lines.enumerated().map {
            Turn(id: $0 + 1, speaker: people.firstIndex(of: $1[0])!, start: Double($0) * 6, end: Double($0) * 6 + 5, text: $1[1])
        })
    return (transcript, (try Date(script.start, strategy: .iso8601), script.notes, people))
}

/// Summarises test meetings (folders with script.json and facts.json) and counts the facts that arrive in the right place.
func benchSummary(_ model: URL, _ folders: [URL]) async throws {
    let clock = ContinuousClock()
    var start = clock.now
    let engine = try TextEngine(model, contextTokens: 32_768)
    print("loaded \(model.lastPathComponent) in \(clock.now - start)")
    for folder in folders {
        let facts = try JSONDecoder().decode(Facts.self, from: Data(contentsOf: folder.appending(path: "facts.json")))
        var (transcript, script) = try readScript(folder)
        let people = script.people
        start = clock.now
        transcript.speakers = try await Summarizer.nameSpeakers(transcript, on: engine)
        let naming = clock.now - start
        if ProcessInfo.processInfo.environment["NAMES_ONLY"] != nil {
            print(folder.lastPathComponent, naming, transcript.speakers.map(\.label))
            continue
        }
        start = clock.now
        let info = MeetingInfo(title: "", start: script.start)
        let summary = try await Summarizer.summarize(transcript, info: info, notes: script.notes, on: engine)
        print("== \(folder.lastPathComponent): names \(naming), summary \(clock.now - start)\n\(summary.markdown(transcript))")

        var missing: [String] = [], total = 0
        func expect(_ name: String, _ ok: Bool) {
            total += 1
            if !ok { missing.append(name) }
        }
        func has(_ text: String, _ pattern: String) -> Bool {
            pattern.isEmpty || text.range(of: pattern.replacing(".", with: "\\."), options: [.regularExpression, .caseInsensitive]) != nil
        }
        for (index, person) in people.enumerated().dropFirst() {
            expect("name \(person)", transcript.speakers[index].guess?.name == facts.names[person])
        }
        let decisions = summary.decisions.map(\.text).joined(separator: "\n")
        for fact in facts.decisions { expect("decision \(fact)", has(decisions, fact)) }
        for fact in facts.notDecisions { expect("no decision \(fact)", !has(decisions, "(^|[^0-9])(\(fact))")) }
        for task in facts.tasks {
            expect("task \(task)", summary.tasks.contains {
                $0.person == task.person && has($0.point.text, task.text) && has($0.due + $0.point.text, task.due)
            })
        }
        let questions = summary.questions.map(\.text).joined(separator: "\n")
        for fact in facts.questions { expect("question \(fact)", has(questions, fact)) }
        let all = summary.markdown(transcript)
        for fact in facts.anywhere { expect("fact \(fact)", has(all, fact)) }
        for fact in facts.never ?? [] {
            expect("never \(fact)", all.range(of: fact, options: [.regularExpression, .caseInsensitive]) == nil)
        }
        let points = summary.decisions + summary.questions + summary.tasks.map(\.point) + summary.topics.flatMap(\.points)
        let doubtful = points.filter { $0.doubtful != nil }.map { "\($0.text) \($0.turns): \($0.doubtful!)" } + (summary.doubtful ?? [])
        print("-- \(model.lastPathComponent) \(folder.lastPathComponent): \(total - missing.count)/\(total) facts, \(points.count) points, doubtful numbers \(doubtful)\n   missing: \(missing)\n")
    }
}
