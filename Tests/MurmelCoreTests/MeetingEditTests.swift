import AVFoundation
import Foundation
import Testing
@testable import MurmelCore

private func tone(_ seconds: Double) -> [Float] {
    (0..<Int(seconds * 16_000)).map { 0.2 * Float(sin(2 * .pi * 300 * Double($0) / 16_000)) }
}

private func sample(in library: URL) throws -> Meeting {
    let meeting = try Meeting.create(MeetingInfo(title: "T", start: Date(timeIntervalSince1970: 1_800_000_000)), in: library)
    let transcript = Transcript(
        speakers: [Speaker(id: 0, name: "Michael"), Speaker(id: 1, name: "Anna")],
        turns: [Turn(id: 1, speaker: 0, start: 0, end: 1, text: "Hallo"), Turn(id: 2, speaker: 1, start: 2, end: 3, text: "Sorvia liefert.")])
    try meeting.save(transcript)
    try meeting.add(
        Summary(
            title: "T", overview: "Alt", decisions: [.init(text: "A", turns: [1], doubtful: ["3"]), .init(text: "B", turns: [2])],
            tasks: [.init(person: "Anna", due: "Freitag", point: .init(text: "Liefern", turns: [2]))],
            topics: [.init(title: "Thema", points: [.init(text: "P", turns: [1])])]), transcript: transcript)
    return meeting
}

@Test func aPauseIsCutOutOfTheRecording() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let writer = try TrackWriter(folder.appending(path: "me.pcm"), start: 100)
    try writer.append(tone(1), at: 100)
    writer.skip(300)
    #expect(try writer.append(tone(1), at: 401.02) == 1)  // goes on right after the first second
    try writer.close()
}

@Test func theLengthOfAMeetingIsWithoutItsPauses() throws {
    var info = MeetingInfo(title: "", start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 1_000))
    #expect(info.seconds == 1_000)
    info.pauses = [.init(at: 100, seconds: 300), .init(at: 200, seconds: 100)]
    #expect(info.seconds == 600)
    // Files of the first version have no pauses.
    let old = try JSON.decoder.decode(MeetingInfo.self, from: Data(#"{"attendees":[],"start":"2026-12-25T22:10:50Z","title":"x"}"#.utf8))
    #expect(old.pauses == nil && old.seconds == nil)
}

@Test func aCorrectedLineKeepsTheOriginal() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let meeting = try sample(in: library)
    #expect(!meeting.isTranscriptEdited)
    try meeting.edit(turn: 2, text: "  Zorvia liefert. ")
    try meeting.edit(turn: 1, text: nil)
    #expect(meeting.transcript?.turns == [Turn(id: 2, speaker: 1, start: 2, end: 3, text: "Zorvia liefert.")])
    #expect(meeting.isTranscriptEdited)
    try meeting.restoreTranscript()
    #expect(meeting.transcript?.turns.map(\.text) == ["Hallo", "Sorvia liefert."])
    #expect(!meeting.isTranscriptEdited)
}

@Test func namesGivenAfterAnEditSurviveTheRestore() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let meeting = try sample(in: library)
    try meeting.edit(turn: 1, text: "Moin")
    try meeting.rename(1, to: "Petra", library: library)
    try meeting.restoreTranscript()
    #expect(meeting.transcript?.speakers.map(\.label) == ["Michael", "Petra"])
}

@Test func theSummaryCanBeEditedInPlace() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let meeting = try sample(in: library), transcript = try #require(meeting.transcript)
    var summary = try #require(meeting.summary)
    let sections = summary.sections(transcript)
    #expect(sections.map(\.title) == ["Decisions", "Tasks", "Thema"])
    summary.setText("A neu", section: sections[0].id, item: 0)
    summary.setText("Alles liefern", section: sections[1].id, item: 0)
    summary.setText("P neu", section: sections[2].id, item: 0)
    summary.setText("", section: sections[0].id, item: 1)  // an emptied point goes away
    #expect(summary.decisions == [.init(text: "A neu", turns: [1])])  // the user has checked the number
    #expect(summary.tasks[0].point.text == "Alles liefern" && summary.tasks[0].person == "Anna")
    #expect(summary.topics[0].points[0].text == "P neu")
    try meeting.add(summary, transcript: transcript)
    #expect(meeting.summaryVersions == [1, 2])
    #expect(meeting.summary(version: 1)?.decisions.count == 2)
    summary.setText("", section: sections[2].id, item: 0)
    #expect(summary.topics.isEmpty)
    // Places that do not exist change nothing.
    let before = summary
    summary.setText("x", section: 99, item: 0)
    summary.setText("x", section: 0, item: 99)
    #expect(summary == before)
}

@Test func picturesRememberTheirMoment() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let meeting = try sample(in: library)
    #expect(meeting.pictures.isEmpty)
    try meeting.add(picture: Data([1]), ending: "png", at: 3_725)
    try meeting.add(picture: Data([2]), ending: "png", at: 5)
    try meeting.add(picture: Data([3]), ending: "jpeg", at: 5)
    let file = library.appending(path: "Folie.png")
    try Data([4]).write(to: file)
    try meeting.add(picture: file)
    #expect(meeting.pictures.map(\.file.lastPathComponent) == ["Picture 0-00-05.jpeg", "Picture 0-00-05.png", "Picture 1-02-05.png", "Folie.png"])
    #expect(meeting.pictures.map(\.time) == [5, 5, 3_725, nil])
    #expect(FileManager.default.fileExists(atPath: file.path))
}

@Test func aSoundFileBecomesAMeeting() async throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    let file = library.appending(path: "Kundengespräch Meier.m4a")
    try SoundFile.write([WaveFile.pcm(tone(3)), WaveFile.pcm(tone(3))], to: file)
    let meeting = try await Meeting.importSound(file, in: library.appending(path: "Meetings"))
    #expect(meeting.info?.title == "Kundengespräch Meier")
    #expect(meeting.info?.source == "Kundengespräch Meier.m4a" && meeting.info?.failure == nil && meeting.info?.warning == nil)
    #expect(abs((meeting.info?.seconds ?? 0) - 3) < 0.2)
    #expect(meeting.needsTranscript)
    let samples = WaveFile.samples(pcm: try Data(contentsOf: meeting.recording(.others)))
    #expect(abs(samples.count - 48_000) < 3_200)
    #expect(Loudness.containsSpeech(samples))

    // Something without sound leaves nothing behind.
    let text = library.appending(path: "Text.m4a")
    try Data("kein Ton".utf8).write(to: text)
    await #expect(throws: (any Error).self) { try await Meeting.importSound(text, in: library.appending(path: "Meetings")) }
    #expect(Meeting.all(in: library.appending(path: "Meetings")).count == 1)
}

@Test func aMeetingAfterACrashHasALength() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let start = Date(timeIntervalSince1970: 1_800_000_000), meeting = try Meeting.create(MeetingInfo(title: "", start: start), in: library)
    try Data(count: 2 * 16_000 * 90).write(to: meeting.recording(.me))
    try Data(count: 2 * 16_000 * 60).write(to: meeting.recording(.others))
    try meeting.update { $0.pauses = [.init(at: 10, seconds: 30)] }
    try meeting.addMissingEnd()
    #expect(meeting.info?.seconds == 90 && meeting.info?.end == start + 120)
    try meeting.addMissingEnd()
    #expect(meeting.info?.end == start + 120)
}
