import FluidAudio
import Foundation

/// Turns 16 kHz mono speech into text on the Neural Engine. Reads its model from disk and never downloads one.
public actor SpeechEngine {
    public enum Model: String, Sendable, CaseIterable {
        /// Fast enough for dictation and live captions.
        case nano
        /// The most accurate open German and English model; used for final meeting transcripts.
        case large

        var folder: String { self == .nano ? "cohere-nano/q8" : "cohere-large/f16" }
        var checkpoint: CohereAsrConfig.Model { self == .nano ? .transcribe2Nano : .transcribe2 }
    }

    public enum Failure: Error, LocalizedError {
        case modelMissing(URL)

        public var errorDescription: String? {
            switch self {
            case .modelMissing(let url): "Speech model missing at \(url.path). Run scripts/fetch-models.sh."
            }
        }
    }

    public static let sampleRate = 16_000

    private let pipeline = CoherePipeline()
    private let models: CoherePipeline.LoadedModels

    public init(_ model: Model, modelsFolder: URL = Folders.models) async throws {
        let folder = modelsFolder.appending(path: model.folder, directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: folder.path) else { throw Failure.modelMissing(folder) }
        models = try await CoherePipeline.loadModels(
            encoderDir: folder, decoderDir: folder, vocabDir: folder,
            model: model.checkpoint, wordTimestamps: model == .large)
    }

    /// The language is detected from the audio, so German and English can be mixed freely.
    public func transcribe(_ samples: [Float]) async throws -> String {
        let result = try await pipeline.transcribeLong(
            audio: samples, models: models, language: nil, transcriptMode: .verbatim)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every word with its time, for long recordings. `speech` says where somebody talks. Needs the large model.
    public func words(
        _ samples: [Float], speech: [ClosedRange<TimeInterval>], progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> [Word] {
        let chunks = SpeechChunks.cut(samples, speech: speech)
        var words: [Word] = []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let result = try await pipeline.transcribeLong(
                audio: chunk.samples, models: models, language: nil, transcriptMode: .verbatim, skipSilentWindows: true)
            let timed = (result.wordTimings ?? []).map { Word($0.word, $0.startTime, $0.endTime) }
            let found = Self.words(in: result.text, times: timed, length: Double(chunk.samples.count) / Double(Self.sampleRate))
                .map { SpeechChunks.restore($0, in: chunk) }
            // Estimated times can fall into a pause, so they say nothing about invented words.
            words += timed.isEmpty ? found : found.filter { Loudness.isAudible(samples, from: $0.start, to: $0.end) }
            progress(Double(index + 1) / Double(chunks.count))
        }
        return words
    }

    /// The model gives no time for signs such as "€" and "%", and in rare cases for nothing at all. No word may get lost.
    static func words(in text: String, times: [Word], length: TimeInterval) -> [Word] {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !times.isEmpty else {
            let step = length / Double(max(1, parts.count))
            return parts.enumerated().map { Word($1, Double($0) * step, Double($0 + 1) * step) }
        }
        var result: [Word] = []
        var next = 0
        for part in parts {
            let plain = Word(part, 0, 0).plain
            if !plain.isEmpty, let match = times[next...].prefix(4).firstIndex(where: { $0.plain == plain }) {
                result.append(Word(part, times[match].start, times[match].end))
                next = match + 1
            } else if let last = result.indices.last {
                result[last].text += " " + part
            } else {
                result.append(Word(part, times[0].start, times[0].start))
            }
        }
        return result
    }
}
