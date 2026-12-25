import Foundation
import Testing
@testable import MurmelCore

/// One word every 0.4 s, starting at `start`.
private func say(_ text: String, at start: TimeInterval) -> [Word] {
    text.split(separator: " ").enumerated().map { Word(String($1), start + Double($0) * 0.4, start + Double($0) * 0.4 + 0.35) }
}

@Test func conversationIsPutInOrder() {
    let me = say("Wie sieht es aus?", at: 0) + say("Prima, danke.", at: 6)
    let others = say("Gut soweit.", at: 2) + say("Ja, bei mir auch.", at: 3.2)
    let spans = [SpeakerSpan(speaker: 5, start: 2, end: 2.9), SpeakerSpan(speaker: 3, start: 3.1, end: 4.9)]
    let (transcript, atMicrophone) = TranscriptBuilder.build(me: me, others: others, spans: spans)
    #expect(atMicrophone == [0])
    #expect(transcript.turns.map(\.speaker) == [0, 1, 2, 0])
    #expect(transcript.turns.map(\.text) == ["Wie sieht es aus?", "Gut soweit.", "Ja, bei mir auch.", "Prima, danke."])
    #expect(transcript.turns.map(\.id) == [1, 2, 3, 4])
    #expect(transcript.speakers.map(\.label) == ["Me", "Speaker 1", "Speaker 2"])
}

@Test func thinkingInTheMiddleOfASentenceDoesNotSplitIt() {
    let me = say("mit einem ganz einfachen", at: 0) + say("Schlüssel.", at: 5) + say("Dann", at: 9) + say("weiter", at: 14)
    #expect(TranscriptBuilder.build(me: me, others: [], spans: []).transcript.turns.map(\.text) == ["mit einem ganz einfachen Schlüssel.", "Dann weiter"])
    let between = TranscriptBuilder.build(me: me, others: say("Mhm", at: 3), spans: []).transcript
    #expect(between.turns.map(\.text) == ["mit einem ganz einfachen", "Mhm", "Schlüssel.", "Dann weiter"])
}

@Test func peopleInOneRoomStaySeparate() {
    let room = say("Hallo zusammen", at: 0) + say("Guten Morgen", at: 4)
    let others = say("Hört man mich", at: 2)
    let (transcript, atMicrophone) = TranscriptBuilder.build(
        me: room, others: others, spans: [SpeakerSpan(speaker: 0, start: 2, end: 3.2)],
        room: [SpeakerSpan(speaker: 0, start: 0, end: 1), SpeakerSpan(speaker: 1, start: 4, end: 5)])
    #expect(transcript.turns.map(\.speaker) == [1, 2, 3])
    #expect(atMicrophone.isSuperset(of: [1, 3]) && !atMicrophone.contains(2))
}

@Test func signsAndUntimedWordsStayInTheTranscript() {
    let times = [Word("Das", 0, 0.2), Word("sind", 0.3, 0.5), Word("5", 0.6, 0.8), Word("mehr.", 1, 1.4)]
    let words = SpeechEngine.words(in: "Das sind 5 % äh mehr.", times: times, length: 2)
    #expect(words == [Word("Das", 0, 0.2), Word("sind", 0.3, 0.5), Word("5 % äh", 0.6, 0.8), Word("mehr.", 1, 1.4)])
    #expect(SpeechEngine.words(in: "Ja, genau.", times: [], length: 2) == [Word("Ja,", 0, 1), Word("genau.", 1, 2)])
    #expect(SpeechEngine.words(in: "", times: [], length: 2).isEmpty)
}

@Test func echoFromTheLoudspeakerIsDropped() {
    let others = say("Der Termin ist am sechzehnten Februar um zehn", at: 1)
    var heard = say("Der Termin ist am sechzehn Februar um zehn", at: 1.1)  // one word misheard
    heard += say("Ja, der Termin passt", at: 5)
    #expect(TranscriptBuilder.withoutEcho(heard, of: others).map(\.text) == ["Ja,", "der", "Termin", "passt"])
    // Agreeing with the same word is no echo.
    #expect(TranscriptBuilder.withoutEcho(say("Genau", at: 1), of: say("Genau so", at: 1)).count == 1)
}

@Test func oneStrayWordDoesNotSplitASentence() {
    let words = say("eins zwei drei vier fünf", at: 0)
    let spans = [
        SpeakerSpan(speaker: 0, start: 0, end: 0.75), SpeakerSpan(speaker: 1, start: 0.78, end: 1.17),
        SpeakerSpan(speaker: 0, start: 1.18, end: 2),
    ]
    #expect(TranscriptBuilder.speakers(of: words, spans: spans) == [0, 0, 0, 0, 0])
}

@Test func monologueIsCutAtSentenceEnds() {
    let words = say(Array(repeating: "Das ist ein Satz.", count: 60).joined(separator: " "), at: 0)
    let turns = TranscriptBuilder.build(me: words, others: [], spans: []).transcript.turns
    #expect(turns.count == 3)
    #expect(turns.allSatisfy { $0.text.hasSuffix(".") })
}

@Test func meetingKeepsEveryOriginal() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let info = MeetingInfo(title: "Start: Web/App", start: Date(timeIntervalSince1970: 1_766_000_000), app: "Zoom")
    let meeting = try Meeting.create(info, in: library)
    let second = try Meeting.create(info, in: library)
    #expect(meeting.folder != second.folder)
    #expect(Meeting.all(in: library).count == 2)
    #expect(meeting.info == info)

    try meeting.save(notes: "Budget?")
    try meeting.add(live: Turn(id: 2, speaker: 1, start: 5, end: 6, text: "später"))
    try meeting.add(live: Turn(id: 1, speaker: 0, start: 1, end: 2, text: "früher"))
    #expect(meeting.liveTurns.map(\.text) == ["früher", "später"])

    #expect(!meeting.needsTranscript)
    try Data(count: 4).write(to: meeting.recording(.me))
    #expect(meeting.needsTranscript)

    var transcript = Transcript(speakers: [Speaker(id: 1)], turns: [Turn(id: 1, speaker: 1, start: 65, end: 70, text: "Hallo")])
    try meeting.save(transcript)
    transcript.speakers[0].name = "Anna"
    #expect(transcript.markdown == "**Anna** [01:05]\nHallo\n")
    try meeting.add(Summary(title: "A", overview: "Erste Fassung und mehr"), transcript: transcript)
    try meeting.add(
        Summary(title: "B", overview: "Zweite und letzte", decisions: [.init(text: "Start im Mai", turns: [1])]), transcript: transcript)
    #expect(meeting.summary?.title == "B")
    #expect(try FileManager.default.contentsOfDirectory(atPath: meeting.folder.appending(path: "summaries").path).count == 2)
    #expect(try String(contentsOf: meeting.folder.appending(path: "summary.md"), encoding: .utf8)
        == "# B\n\nZweite und letzte\n\n## Entscheidungen\n\n- Start im Mai [01:05]\n")
    #expect(meeting.searchText.contains("Budget?") && meeting.searchText.contains("Hallo"))
}

@Test func silenceIsCutOutAndTimesAreRestored() {
    let rate = SpeechEngine.sampleRate
    let samples = [Float](repeating: 0.1, count: 100 * rate)
    // Two pieces close together become one; the last one does not fit into the first chunk any more.
    let chunks = SpeechChunks.cut(samples, speech: [60...62, 10...12, 12.3...13, 70...95])
    #expect(chunks.map(\.pieces.count) == [2, 1])
    #expect(chunks.allSatisfy { Double($0.samples.count) <= SpeechChunks.limit * Double(rate) })
    let second = chunks[0].pieces[1]
    #expect(second.there == 59.75)
    let word = SpeechChunks.restore(Word("da", second.here + 1, second.here + 1.2), in: chunks[0])
    #expect(abs(word.start - 60.75) < 0.001 && abs(word.end - 60.95) < 0.001)
    #expect(SpeechChunks.cut(samples, speech: []).isEmpty)
}
