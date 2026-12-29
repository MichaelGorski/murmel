import FluidAudio
import Foundation

/// Turns 16 kHz mono speech into text. Reads its model from disk and never downloads one.
public actor SpeechEngine {
    public enum Model: String, Sendable, CaseIterable {
        /// TinyASR: very small and fast, on the processor.
        case tiny
        /// Cohere Transcribe 2.0 Nano: more accurate, on the Neural Engine.
        case nano
        /// Cohere Transcribe 2.0: the most accurate open German and English model, and the slowest.
        case large

        /// The final transcript of a meeting needs the time of every word, which nano does not give.
        public static let forMeetings = [tiny, large]

        public var name: String {
            switch self {
            case .tiny: "TinyASR"
            case .nano: "Cohere Nano"
            case .large: "Cohere Large"
            }
        }

        var folder: String {
            switch self {
            case .tiny: "tinyasr/models"
            case .nano: "cohere-nano/q8"
            case .large: "cohere-large/f16"
            }
        }

        public func isInstalled(in modelsFolder: URL = Folders.models) -> Bool {
            FileManager.default.fileExists(atPath: modelsFolder.appending(path: folder).path)
        }
    }

    public enum Failure: Error, LocalizedError {
        case modelMissing(URL)
        case modelBroken(String, String)

        public var errorDescription: String? {
            switch self {
            case .modelMissing(let url): "Speech model missing at \(url.path). Run scripts/fetch-models.sh."
            case .modelBroken(let name, let reason): "The speech model \(name) cannot be used. Run scripts/fetch-models.sh. \(reason)"
            }
        }
    }

    private enum Recogniser {
        case tiny(TinyRecogniser)
        case cohere(CoherePipeline, CoherePipeline.LoadedModels)
    }

    public static let sampleRate = 16_000

    private let recogniser: Recogniser

    public init(_ model: Model, modelsFolder: URL = Folders.models) async throws {
        let folder = modelsFolder.appending(path: model.folder, directoryHint: .isDirectory)
        guard model.isInstalled(in: modelsFolder) else { throw Failure.modelMissing(folder) }
        if model == .tiny {
            recogniser = .tiny(try TinyRecogniser(folder: folder))
        } else {
            recogniser = .cohere(CoherePipeline(), try await CoherePipeline.loadModels(
                encoderDir: folder, decoderDir: folder, vocabDir: folder,
                model: model == .nano ? .transcribe2Nano : .transcribe2, wordTimestamps: model == .large))
        }
    }

    /// The language is detected from the audio. `source` names whose speech it is, because the next words of the same
    /// person are probably in the same language.
    public func transcribe(_ samples: [Float], source: String = "") async throws -> String {
        switch recogniser {
        case .tiny(let tiny): return try tiny.words(samples, source: source).map(\.text).joined(separator: " ")
        case .cohere(let pipeline, let models):
            let result = try await pipeline.transcribeLong(audio: samples, models: models, language: nil, transcriptMode: .verbatim)
            return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Every word with its time, for long recordings. `speech` says where somebody talks. The nano model only estimates the times.
    public func words(
        _ samples: [Float], speech: [ClosedRange<TimeInterval>], source: String = "", progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> [Word] {
        let chunks = SpeechChunks.cut(samples, speech: speech)
        var words: [Word] = []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let (found, areTimed) = try await timedWords(chunk.samples, source: source)
            let restored = found.map { SpeechChunks.restore($0, in: chunk) }
            // Estimated times can fall into a pause, so they say nothing about invented words.
            words += areTimed ? restored.filter { Loudness.isAudible(samples, from: $0.start, to: $0.end) } : restored
            progress(Double(index + 1) / Double(chunks.count))
        }
        return words
    }

    /// The words of one chunk, and whether their times were heard or only estimated.
    private func timedWords(_ samples: [Float], source: String) async throws -> (words: [Word], areTimed: Bool) {
        switch recogniser {
        case .tiny(let tiny): return (try tiny.words(samples, source: source), true)
        case .cohere(let pipeline, let models):
            let result = try await pipeline.transcribeLong(
                audio: samples, models: models, language: nil, transcriptMode: .verbatim, skipSilentWindows: true)
            let timed = (result.wordTimings ?? []).map { Word($0.word, $0.startTime, $0.endTime) }
            return (Self.words(in: result.text, times: timed, length: Double(samples.count) / Double(Self.sampleRate)), !timed.isEmpty)
        }
    }

    /// Cohere gives no time for signs such as "€" and "%", and in rare cases for nothing at all. No word may get lost.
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
