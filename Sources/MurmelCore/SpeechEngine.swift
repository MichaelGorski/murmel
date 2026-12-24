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

    public init(_ model: Model, modelsFolder: URL = SpeechEngine.defaultModelsFolder) async throws {
        let folder = modelsFolder.appending(path: model.folder, directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: folder.path) else { throw Failure.modelMissing(folder) }
        models = try await CoherePipeline.loadModels(
            encoderDir: folder, decoderDir: folder, vocabDir: folder,
            model: model.checkpoint, wordTimestamps: false)
    }

    /// The language is detected from the audio, so German and English can be mixed freely.
    public func transcribe(_ samples: [Float]) async throws -> String {
        let result = try await pipeline.transcribeLong(
            audio: samples, models: models, language: nil, transcriptMode: .verbatim)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static var defaultModelsFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Murmel/Models", directoryHint: .isDirectory)
    }
}
