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
        let isRoom = try await hearsSeveralVoices(
            in: me, words: TranscriptBuilder.withoutEcho(myWords, of: otherWords), spans: mySpans, hasRemoteSpeech: !otherWords.isEmpty,
            with: speakers)
        var (transcript, atMicrophone) = TranscriptBuilder.build(
            me: myWords, others: otherWords, spans: spans, room: isRoom ? mySpans : [])

        var prints: [Int: [Float]] = [:]
        for speaker in transcript.speakers {
            let turns = transcript.turns.filter { $0.speaker == speaker.id }
            prints[speaker.id] = try await speakers.voicePrint(atMicrophone.contains(speaker.id) ? me : others, turns: turns)
        }
        // Without a readable book there are no guesses, but the transcript is more important.
        var book = try? VoiceBook.load(from: library)
        if let own = prints[0] {
            book?.learn(owner, print: own)
            try book?.save(to: library)
        }
        let known = book?.names(for: prints.filter { $0.key != 0 }, except: isRoom ? nil : owner) ?? [:]
        for index in transcript.speakers.indices {
            let id = transcript.speakers[index].id
            if id == 0 { transcript.speakers[index].name = owner }
            else if let name = known[id] { transcript.speakers[index].guess = NameGuess(name: name, source: .voice) }
        }
        try meeting.save(voicePrints: prints)
        try meeting.save(transcript)
    }

    /// True when several people sit at this microphone. One person alone must never be split in two, so every voice needs
    /// a fair share of the words and has to sound clearly different.
    private static func hearsSeveralVoices(
        in samples: [Float], words: [Word], spans: [SpeakerSpan], hasRemoteSpeech: Bool, with engine: SpeakerEngine
    ) async throws -> Bool {
        // Without headphones, a few words of the others always remain in the microphone. That is not a second person here.
        let share = hasRemoteSpeech ? 0.15 : 0.05
        let transcript = TranscriptBuilder.build(me: words, others: [], spans: [], room: spans).transcript
        var prints: [[Float]] = []
        for speaker in transcript.speakers {
            let turns = transcript.turns.filter { $0.speaker == speaker.id }
            let count = turns.reduce(0) { $0 + WordErrors.words($1.text).count }
            guard count >= 10, Double(count) >= share * Double(words.count), let print = try await engine.voicePrint(samples, turns: turns) else { continue }
            if !prints.contains(where: { VoiceBook.likeness($0, print) >= VoiceBook.threshold }) { prints.append(print) }
        }
        return prints.count > 1
    }

    /// Finds names and writes the summary. `model` is loaded only for this.
    public static func summarize(_ meeting: Meeting, model: URL = TextEngine.summaryModel, progress: Progress) async throws {
        guard let transcript = meeting.transcript, let info = meeting.info, !transcript.turns.isEmpty else { return }
        progress(.summary)
        // About three letters per token, and room for the answer.
        let size = transcript.turns.reduce(meeting.notes.count) { $0 + $1.text.count + 24 } / 3 + 8_000
        let engine = try TextEngine(model, contextTokens: max(16_384, size))
        // Names are a help, not a condition.
        let guesses = (try? await Summarizer.nameSpeakers(transcript, on: engine)) ?? []
        try Task.checkCancellation()
        let basis = try meeting.add(guesses: guesses) ?? transcript
        let summary = try await Summarizer.summarize(basis, info: info, notes: meeting.notes, on: engine)
        try meeting.add(summary, writtenFrom: basis)
    }

    /// Replaces the two raw tracks by one small stereo file (left: me, right: the others), or by nothing.
    public static func storeSound(_ meeting: Meeting, keep: Bool, progress: Progress) throws {
        guard meeting.transcript != nil else { return }
        progress(.sound)
        let me = try data(meeting, .me), others = try data(meeting, .others)
        let count = max(me.count, others.count) / 2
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

    /// `left` and `right` are bare 16 bit samples.
    private static func writeSound(_ left: Data, _ right: Data, to url: URL) throws {
        let file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: SpeechEngine.sampleRate, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 48_000,
            ])
        let count = max(left.count, right.count) / 2, size = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(size)) else { return }
        for start in stride(from: 0, to: count, by: size) {
            let length = min(size, count - start)
            buffer.frameLength = AVAudioFrameCount(length)
            for (channel, data) in [left, right].enumerated() {
                let samples = WaveFile.samples(pcm: data.dropFirst(2 * start).prefix(2 * length))
                let target = buffer.floatChannelData![channel]
                for index in 0..<length { target[index] = index < samples.count ? samples[index] : 0 }
            }
            try file.write(from: buffer)
        }
        file.close()
    }

    private static func samples(_ meeting: Meeting, _ track: Meeting.Track) throws -> [Float] {
        WaveFile.samples(pcm: try data(meeting, track))
    }

    private static func data(_ meeting: Meeting, _ track: Meeting.Track) throws -> Data {
        let file = meeting.recording(track)
        return FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file, options: .mappedIfSafe) : Data()
    }
}
