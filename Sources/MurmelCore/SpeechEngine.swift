import FluidAudio
import Foundation

/// Turns 16 kHz mono speech into text. Reads its model from disk and never downloads one.
public actor SpeechEngine {
    public enum Model: Hashable, Sendable, RawRepresentable {
        /// TinyASR: very small and fast, on the processor.
        case tiny
        /// Cohere Transcribe 2.0 Nano: more accurate, on the Neural Engine.
        case nano
        /// Cohere Transcribe 2.0: the most accurate open German and English model, and the slowest.
        case large
        /// A Whisper model that the user added, by the name of its file.
        case custom(String)

        public static let builtIn = [nano, large, tiny]
        /// The final transcript of a meeting needs the time of every word, which nano does not give.
        public static let builtInForMeetings = [large, tiny]

        private static let mark = "custom:"

        public init?(rawValue: String) {
            if rawValue.hasPrefix(Self.mark) { self = .custom(String(rawValue.dropFirst(Self.mark.count))) }
            else if let model = Self.builtIn.first(where: { $0.rawValue == rawValue }) { self = model }
            else { return nil }
        }

        public var rawValue: String {
            switch self {
            case .tiny: "tiny"
            case .nano: "nano"
            case .large: "large"
            case .custom(let file): Self.mark + file
            }
        }

        public var name: String {
            switch self {
            case .tiny: "TinyASR"
            case .nano: "Cohere Nano"
            case .large: "Cohere Large"
            case .custom(let file): URL(filePath: file).deletingPathExtension().lastPathComponent
            }
        }

        func place(in modelsFolder: URL) -> URL {
            switch self {
            case .tiny: modelsFolder.appending(path: "tinyasr/models", directoryHint: .isDirectory)
            case .nano: modelsFolder.appending(path: "cohere-nano/q8", directoryHint: .isDirectory)
            case .large: modelsFolder.appending(path: "cohere-large/f16", directoryHint: .isDirectory)
            case .custom(let file): CustomModels().file(file)
            }
        }

        public func isInstalled(in modelsFolder: URL = Folders.models) -> Bool {
            FileManager.default.fileExists(atPath: place(in: modelsFolder).path)
        }
    }

    public enum Failure: Error, LocalizedError {
        case modelMissing(URL)
        case modelBroken(String, String)

        public var errorDescription: String? {
            switch self {
            case .modelMissing(let url): "Speech model missing at \(url.path). Run scripts/fetch-models.sh."
            case .modelBroken(let name, let reason): "The speech model \(name) cannot be read. \(reason)"
            }
        }
    }

    private enum Recogniser {
        case tiny(TinyRecogniser)
        case cohere(CoherePipeline, CoherePipeline.LoadedModels)
        case whisper(WhisperRecogniser)
    }

    public static let sampleRate = 16_000

    private let recogniser: Recogniser

    public init(_ model: Model, modelsFolder: URL = Folders.models) async throws {
        let place = model.place(in: modelsFolder)
        guard model.isInstalled(in: modelsFolder) else { throw Failure.modelMissing(place) }
        switch model {
        case .tiny: recogniser = .tiny(try TinyRecogniser(folder: place))
        case .nano, .large:
            recogniser = .cohere(CoherePipeline(), try await CoherePipeline.loadModels(
                encoderDir: place, decoderDir: place, vocabDir: place,
                model: model == .nano ? .transcribe2Nano : .transcribe2, wordTimestamps: model == .large))
        case .custom: recogniser = .whisper(try Self.whisper(place))
        }
    }

    /// A Whisper model anywhere on the disk.
    public init(file: URL) throws { recogniser = .whisper(try Self.whisper(file)) }

    private static func whisper(_ file: URL) throws -> WhisperRecogniser {
        do { return try WhisperRecogniser(file) } catch { throw Failure.modelBroken(file.lastPathComponent, "") }
    }

    /// The language is detected from the audio. `source` names whose speech it is, because the next words of the same
    /// person are probably in the same language.
    public func transcribe(_ samples: [Float], source: String = "") async throws -> String {
        switch recogniser {
        case .tiny(let tiny): return try tiny.words(samples, source: source).map(\.text).joined(separator: " ")
        case .cohere(let pipeline, let models):
            let result = try await pipeline.transcribeLong(audio: samples, models: models, language: nil, transcriptMode: .verbatim)
            return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .whisper(let whisper): return try whisper.words(samples).map(\.text).joined(separator: " ")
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
        case .whisper(let whisper): return (try whisper.words(samples), true)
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
