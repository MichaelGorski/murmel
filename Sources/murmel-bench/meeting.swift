import FluidAudio
import Foundation
import MurmelCore

private struct Truth: Decodable {
    let speaker: String
    let start, end: TimeInterval
    let text: String
}

/// Transcribes a test meeting made by Tests/Fixtures/meeting/build.py and compares it with what was really said.
/// With a folder of VBx models, compares both ways to tell speakers apart.
func benchMeeting(_ folder: URL, vbx: URL?) async throws {
    let clock = ContinuousClock()
    let me = try samples(folder.appending(path: "me.wav")), others = try samples(folder.appending(path: "others.wav"))
    let truth = try JSONDecoder().decode([Truth].self, from: Data(contentsOf: folder.appending(path: "truth.json")))

    var start = clock.now
    let speakers = try await SpeakerEngine()
    print("speaker models loaded in \(clock.now - start)")
    start = clock.now
    let mySpans = try await speakers.spans(me), spans = try await speakers.spans(others)
    print("speakers found in \(clock.now - start)")
    start = clock.now
    let speech = try await SpeechEngine(.large)
    print("speech model loaded in \(clock.now - start)")
    start = clock.now
    let myWords = try await speech.words(me, speech: mySpans.map(\.range))
    let otherWords = try await speech.words(others, speech: spans.map(\.range))
    print("transcribed \(me.count / 16_000) s in \(clock.now - start)")
    let transcript = TranscriptBuilder.build(me: myWords, others: otherWords, spans: spans)
    print(transcript.markdown)
    score(transcript, truth, "Nemotron 3")

    var prints: [(Int, [Float])] = []
    for speaker in transcript.speakers {
        let turns = transcript.turns.filter { $0.speaker == speaker.id }
        // Two halves of the same voice must be closer to each other than two different voices.
        for half in [turns.enumerated().filter { $0.offset % 2 == 0 }, turns.enumerated().filter { $0.offset % 2 == 1 }] {
            if let print = try await speakers.voicePrint(speaker.id == 0 ? me : others, turns: half.map(\.element)) {
                prints.append((speaker.id, print))
            }
        }
    }
    var same: [Float] = [], different: [Float] = []
    for (index, a) in prints.enumerated() {
        for b in prints[(index + 1)...] {
            let likeness = zip(a.1, b.1).reduce(0) { $0 + $1.0 * $1.1 }
            if a.0 == b.0 { same.append(likeness) } else { different.append(likeness) }
        }
    }
    print("voice prints: same voice \(same.min() ?? 0) or more, different voices \(different.max() ?? 0) or less")

    if let vbx {
        let models = try await OfflineDiarizerModels.load(from: vbx)
        let manager = OfflineDiarizerManager()
        manager.initialize(models: models)
        start = clock.now
        let result = try await manager.process(audio: others)
        print("VBx took \(clock.now - start)")
        let ids = Array(Set(result.segments.map(\.speakerId))).sorted()
        let spans = result.segments.map {
            SpeakerSpan(
                speaker: ids.firstIndex(of: $0.speakerId)!, start: TimeInterval($0.startTimeSeconds), end: TimeInterval($0.endTimeSeconds))
        }
        score(TranscriptBuilder.build(me: myWords, others: otherWords, spans: spans), truth, "VBx")
    }
}

private func score(_ transcript: Transcript, _ truth: [Truth], _ name: String) {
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
    print("\(name): \(transcript.speakers.count) speakers of \(Set(truth.map(\.speaker)).count), \(transcript.turns.count) turns of \(truth.count), \(errors)/\(words) words wrong or with the wrong person")
}
