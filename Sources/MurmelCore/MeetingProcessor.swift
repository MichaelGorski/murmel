import AVFoundation
import Foundation

/// Turns a finished recording into transcript, names, summary and one small sound file. Every step saves its result, so
/// it can be repeated after an error or a crash. The models are loaded for this and released afterwards.
public enum MeetingProcessor {
    public enum Step: Sendable, Equatable {
        case voices
        case transcript(Double)
        case sound
        case summary
    }
    public typealias Progress = @Sendable (Step) -> Void

    /// `owner` is the name of the person at this Mac.
    public static func transcribe(_ meeting: Meeting, owner: String, library: URL = Folders.library, progress: Progress) async throws {
        let me = try samples(meeting, .me), others = try samples(meeting, .others)
        progress(.voices)
        let speakers = try await SpeakerEngine()
        let mySpans = Loudness.containsSpeech(me) ? try await speakers.spans(me) : []
        let spans = Loudness.containsSpeech(others) ? try await speakers.spans(others) : []

        progress(.transcript(0))
        let speech = try await SpeechEngine(.large)
        let share = Double(mySpans.count) / Double(max(1, mySpans.count + spans.count))
        let myWords = try await speech.words(me, speech: mySpans.map(\.range)) { progress(.transcript($0 * share)) }
        let otherWords = try await speech.words(others, speech: spans.map(\.range)) {
            progress(.transcript(share + $0 * (1 - share)))
        }
        // Several voices at the microphone and none in the Mac's sound: everyone sits in the same room.
        let isRoom = spans.isEmpty && Set(mySpans.map(\.speaker)).count > 1
        var transcript =
            isRoom
            ? TranscriptBuilder.build(me: [], others: myWords, spans: mySpans)
            : TranscriptBuilder.build(me: myWords, others: otherWords, spans: spans)

        var prints: [Int: [Float]] = [:]
        for speaker in transcript.speakers {
            let turns = transcript.turns.filter { $0.speaker == speaker.id }
            prints[speaker.id] = try await speakers.voicePrint(isRoom || speaker.id == 0 ? me : others, turns: turns)
        }
        var book = VoiceBook.load(from: library)
        if let own = prints[0] {
            book.learn(owner, print: own)
            try book.save(to: library)
        }
        let known = book.names(for: prints.filter { $0.key != 0 })
        for index in transcript.speakers.indices {
            let id = transcript.speakers[index].id
            if id == 0 { transcript.speakers[index].name = owner }
            else if let name = known[id] { transcript.speakers[index].guess = NameGuess(name: name, source: .voice) }
        }
        try meeting.save(voicePrints: prints)
        try meeting.save(transcript)
    }

    /// Finds names and writes the summary. `model` is loaded only for this.
    public static func summarize(_ meeting: Meeting, model: URL = TextEngine.summaryModel, progress: Progress) async throws {
        guard var transcript = meeting.transcript, var info = meeting.info, !transcript.turns.isEmpty else { return }
        progress(.summary)
        // About three letters per token, and room for the answer.
        let size = transcript.turns.reduce(meeting.notes.count) { $0 + $1.text.count + 24 } / 3 + 8_000
        let engine = try TextEngine(model, contextTokens: max(16_384, size))
        let speakers = try await Summarizer.nameSpeakers(transcript, on: engine)
        if speakers != transcript.speakers {
            transcript.speakers = speakers
            try meeting.save(transcript)
        }
        let summary = try await Summarizer.summarize(transcript, info: info, notes: meeting.notes, on: engine)
        try meeting.add(summary, transcript: transcript)
        if info.title.isEmpty {
            info.title = summary.title
            try meeting.save(info)
        }
    }

    /// Replaces the two raw tracks by one small stereo file (left: me, right: the others), or by nothing.
    public static func storeSound(_ meeting: Meeting, keep: Bool, progress: Progress) throws {
        guard meeting.transcript != nil else { return }
        progress(.sound)
        let me = try samples(meeting, .me), others = try samples(meeting, .others)
        let count = max(me.count, others.count)
        if keep, count > 0 {
            let part = meeting.folder.appending(path: "audio.part.m4a")
            try writeSound(me, others, to: part)
            // The raw tracks go only when the new file is really complete.
            let written = try AVAudioFile(forReading: part).length
            guard abs(Int(written) - count) < SpeechEngine.sampleRate else { throw CocoaError(.fileWriteUnknown) }
            _ = try? FileManager.default.removeItem(at: meeting.audio)
            try FileManager.default.moveItem(at: part, to: meeting.audio)
        }
        for track in Meeting.Track.allCases { try? FileManager.default.removeItem(at: meeting.recording(track)) }
    }

    private static func writeSound(_ left: [Float], _ right: [Float], to url: URL) throws {
        let file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: SpeechEngine.sampleRate, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 48_000,
            ])
        let count = max(left.count, right.count), size = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(size)) else { return }
        for start in stride(from: 0, to: count, by: size) {
            let length = min(size, count - start)
            buffer.frameLength = AVAudioFrameCount(length)
            for (channel, samples) in [left, right].enumerated() {
                let target = buffer.floatChannelData![channel]
                for index in 0..<length { target[index] = start + index < samples.count ? samples[start + index] : 0 }
            }
            try file.write(from: buffer)
        }
        file.close()
    }

    private static func samples(_ meeting: Meeting, _ track: Meeting.Track) throws -> [Float] {
        let file = meeting.recording(track)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return WaveFile.samples(pcm: try Data(contentsOf: file, options: .mappedIfSafe))
    }
}
