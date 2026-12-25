import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import MurmelCore

private func tone(_ seconds: Double) -> [Float] {
    (0..<Int(seconds * 16_000)).map { 0.2 * Float(sin(2 * .pi * 300 * Double($0) / 16_000)) }
}

@Test func interruptedTrackStaysOnTheClock() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "me.pcm")
    let writer = try TrackWriter(file, start: 100)
    #expect(try writer.append(tone(1), at: 100.02) == 0)  // the usual delay is no gap
    #expect(try writer.append(tone(1), at: 105) == 5)  // the headphones changed
    // Everything is on disk before the track is closed.
    #expect(try Data(contentsOf: file).count == 6 * 16_000 * 2)
    try writer.close()
}

@Test func captionsComeAtPauses() async {
    let turns = Mutex<[Turn]>([])
    let captions = LiveCaptions(
        speaker: 1, transcribe: { "\(Int((Double($0.count) / 16_000).rounded())) s" }, onTurn: { turn in turns.withLock { $0.append(turn) } })
    var time = 0.0
    for sound in [[Float](repeating: 0, count: 80_000), tone(3), [Float](repeating: 0, count: 32_000), tone(60)] {
        for start in stride(from: 0, to: sound.count, by: 1600) {
            await captions.add(Array(sound[start..<min(start + 1600, sound.count)]), at: time)
            time += 0.1
        }
    }
    await captions.finish()
    let result = turns.withLock { $0 }
    #expect(result.count == 4)  // one after the pause, then a long speech in parts
    #expect(abs(result[0].start - 4.2) < 0.5)
    #expect(result.allSatisfy { $0.speaker == 1 && $0.end - $0.start < 30 })
}

@Test func callsAreNoticedInEveryApp() {
    func process(_ id: String, mic: Bool, sound: Bool) -> AudioProcess {
        AudioProcess(pid: 1, bundleID: id, usesMicrophone: mic, playsSound: sound)
    }
    var detector = CallDetector()
    let dictation = process("com.electron.wispr-flow", mic: true, sound: false)
    let music = process("com.spotify.client", mic: false, sound: true)
    #expect(detector.update([dictation, music], at: 0) == nil)
    #expect(detector.update([dictation, music], at: 60) == nil)
    // A browser listens and plays in different helpers.
    let call = [process("com.google.Chrome.helper", mic: true, sound: false), process("com.google.Chrome.helper.Renderer", mic: false, sound: true)]
    #expect(detector.update(call, at: 61) == nil)
    #expect(detector.update(call, at: 66) == .began(app: "com.google.Chrome"))
    #expect(detector.update([process("com.google.Chrome.helper", mic: true, sound: false)], at: 90) == nil)
    #expect(detector.update([], at: 95) == nil)
    #expect(detector.update(call, at: 97) == nil)
    #expect(detector.update([], at: 107) == .ended(app: "com.google.Chrome"))
}

@Test func voicesGetEachNameOnce() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    var book = VoiceBook()
    book.learn("Anna", print: [1, 0, 0])
    book.learn("Jonas", print: [0, 1, 0])
    try book.save(to: folder)
    let loaded = try VoiceBook.load(from: folder)
    #expect(loaded == book)
    #expect(loaded.names(for: [1: [0.9, 0.436, 0], 2: [0.99, 0.141, 0], 3: [0, 0, 1]]) == [2: "Anna"])
    #expect(loaded.names(for: [1: [1, 0, 0]], except: "Anna").isEmpty)

    // A corrected voice loses its wrong name.
    book.learn("Petra", print: [1, 0, 0])
    #expect(book.names(for: [1: [1, 0, 0]]) == [1: "Petra"])
    #expect(book.voices.map(\.name) == ["Jonas", "Petra"])

    try Data("{".utf8).write(to: folder.appending(path: "voices.json"))
    #expect(throws: (any Error).self) { try VoiceBook.load(from: folder) }
}

@Test func whatTheUserTypesDuringTheSummaryWins() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let meeting = try Meeting.create(MeetingInfo(title: "", start: .now), in: library)
    let turns = [Turn(id: 1, speaker: 1, start: 0, end: 1, text: "Hallo"), Turn(id: 2, speaker: 2, start: 1, end: 2, text: "Moin")]
    try meeting.save(Transcript(speakers: [Speaker(id: 1), Speaker(id: 2)], turns: turns))

    // A name is entered while the model looks for names …
    try meeting.rename(1, to: "Anna", library: library)
    let guess = { NameGuess(name: $0, source: .introduction) }
    let basis = try #require(try meeting.add(guesses: [Speaker(id: 1, guess: guess("Peter")), Speaker(id: 2, guess: guess("Jonas"))]))
    #expect(basis.speakers == [Speaker(id: 1, name: "Anna"), Speaker(id: 2, guess: guess("Jonas"))])

    // … and another one, with a title, while it writes the summary.
    try meeting.rename(2, to: "Jan", library: library)
    try meeting.update { $0.title = "Eigener Titel" }
    try meeting.add(Summary(title: "Modell", overview: "Anna und Jonas sprechen."), writtenFrom: basis)
    #expect(meeting.summary?.overview == "Anna und Jan sprechen.")
    #expect(meeting.info?.title == "Eigener Titel")
}

@Test func soundIsStoredBeforeTheRawTracksGo() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let meeting = try Meeting.create(MeetingInfo(title: "Ton", start: .now), in: library)
    try WaveFile.pcm(tone(4)).write(to: meeting.recording(.me))
    try WaveFile.pcm(tone(6)).write(to: meeting.recording(.others))
    // Without a transcript nothing is touched.
    try MeetingProcessor.storeSound(meeting, keep: true) { _ in }
    #expect(meeting.needsTranscript)
    try meeting.save(Transcript(speakers: [], turns: []))
    try MeetingProcessor.storeSound(meeting, keep: true) { _ in }
    let file = try AVAudioFile(forReading: meeting.audio)
    #expect(abs(Double(file.length) / 16_000 - 6) < 0.3 && file.processingFormat.channelCount == 2)
    #expect(!FileManager.default.fileExists(atPath: meeting.recording(.me).path))
}

@Test func renamingReachesTranscriptSummaryAndVoices() throws {
    let library = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: library) }
    let meeting = try Meeting.create(MeetingInfo(title: "Name", start: .now), in: library)
    let transcript = Transcript(
        speakers: [Speaker(id: 1, guess: NameGuess(name: "Peter", source: .introduction))],
        turns: [Turn(id: 1, speaker: 1, start: 0, end: 1, text: "Hallo")])
    try meeting.save(transcript)
    try meeting.save(voicePrints: [1: [1, 0]])
    try meeting.add(
        Summary(title: "T", overview: "Peter plant Petersilie.", tasks: [.init(person: "Peter", due: "", point: .init(text: "x", turns: [1]))]),
        transcript: transcript)
    try meeting.rename(1, to: " Petra ", library: library)
    #expect(meeting.transcript?.speakers == [Speaker(id: 1, name: "Petra")])
    #expect(meeting.summary?.overview == "Petra plant Petersilie.")
    #expect(meeting.summary?.tasks[0].person == "Petra")
    #expect(try VoiceBook.load(from: library).names(for: [4: [1, 0]]) == [4: "Petra"])
}
