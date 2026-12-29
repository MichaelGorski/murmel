import Foundation
import MurmelCore

private struct Truth: Decodable {
    let speaker: String
    let start, end: TimeInterval
    let text: String
}

/// Who sits where: the test meeting as it is, everyone in one room, or the three others in one room and "me" far away.
enum Seating: String { case call, room, mixed }

/// Runs a test meeting made by Tests/Fixtures/meeting/build.py through the app's own steps and compares the transcript
/// with what was really said.
func benchMeeting(_ model: SpeechEngine.Model, _ folder: URL, _ seating: Seating) async throws {
    let me = try samples(folder.appending(path: "me.wav")), others = try samples(folder.appending(path: "others.wav"))
    let truth = try JSONDecoder().decode([Truth].self, from: Data(contentsOf: folder.appending(path: "truth.json")))
    let library = FileManager.default.temporaryDirectory.appending(path: "bench-\(UUID())", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: library) }
    let meeting = try Meeting.create(MeetingInfo(title: "", start: .now), in: library)
    let (microphone, sound): ([Float], [Float]) =
        switch seating {
        case .call: (me, others)
        case .room: (zip(me, others).map { $0 + $1 }, [])
        case .mixed: (others, me)
        }
    try WaveFile.pcm(microphone).write(to: meeting.recording(.me))
    try WaveFile.pcm(sound).write(to: meeting.recording(.others))

    let start = ContinuousClock.now
    try await MeetingProcessor.transcribe(meeting, owner: "Me", library: library, speech: { try await SpeechEngine(model) }) { _ in }
    let time = ContinuousClock.now - start
    guard let transcript = meeting.transcript else { return }
    print(transcript.markdown)
    print("\(seating.rawValue): \(me.count / 16_000) s of sound in \(time), models included")
    score(transcript, truth)
    let engine = try TextEngine(TextEngine.summaryModel, contextTokens: 16_384)
    print("names:", try await Summarizer.nameSpeakers(transcript, on: engine).map(\.label))
    // One voice is already known, as in most later meetings.
    var known = transcript
    known.speakers[1].name = "Known Voice"
    print("names:", try await Summarizer.nameSpeakers(known, on: engine).map(\.label))
}

private func score(_ transcript: Transcript, _ truth: [Truth]) {
    // Each found speaker stands for the person whose words overlap most.
    var overlap: [Int: [String: Double]] = [:]
    for turn in transcript.turns {
        for line in truth {
            overlap[turn.speaker, default: [:]][line.speaker, default: 0] += max(0, min(turn.end, line.end) - max(turn.start, line.start))
        }
    }
    let person = overlap.mapValues { $0.max { $0.value < $1.value }?.key ?? "?" }
    var errors = 0, words = 0
    for name in Set(truth.map(\.speaker)) {
        let said = truth.filter { $0.speaker == name }.map(\.text).joined(separator: " ")
        let heard = transcript.turns.filter { person[$0.speaker] == name }.map(\.text).joined(separator: " ")
        errors += WordErrors.count(reference: said, heard: heard)
        words += WordErrors.words(said).count
    }
    print("\(transcript.speakers.count) speakers of \(Set(truth.map(\.speaker)).count), \(transcript.turns.count) turns of \(truth.count), \(errors)/\(words) words wrong or with the wrong person")
}
