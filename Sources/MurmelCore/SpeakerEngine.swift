import FluidAudio
import Foundation

/// Tells voices apart and recognises them again. Runs only after a meeting.
public actor SpeakerEngine {
    private let diarizer: Nemotron3Diarizer
    private let embedder: CampPlusEmbedder

    public init(modelsFolder: URL = Folders.models) async throws {
        let folder = modelsFolder.appending(path: "nemotron3-diarization", directoryHint: .isDirectory)
        var config = Nemotron3Config.offline
        config.modelFileName = "monolithic/v2/Nemotron3Diarizer_offline.mlmodelc"
        let model = folder.appending(path: config.modelFileName)
        let voices = modelsFolder.appending(path: "campplus", directoryHint: .isDirectory)
        for url in [model, voices] where !FileManager.default.fileExists(atPath: url.path) {
            throw SpeechEngine.Failure.modelMissing(url)
        }
        diarizer = Nemotron3Diarizer(config: config, models: try await Nemotron3Models.load(config: config, directory: folder))
        embedder = CampPlusEmbedder(models: try CampPlusModels.load(from: voices))
    }

    /// Who speaks when, for up to eight voices.
    public func spans(_ samples: [Float]) throws -> [SpeakerSpan] {
        let (probabilities, frames) = try diarizer.processComplete(samples)
        return Nemotron3Diarizer.segments(probabilities: probabilities, frameCount: frames).map {
            SpeakerSpan(speaker: $0.speakerIndex, start: TimeInterval($0.startSeconds), end: TimeInterval($0.endSeconds))
        }
    }

    /// A fingerprint of the voice in these stretches of speech; nil when there is too little of it.
    public func voicePrint(_ samples: [Float], turns: [Turn]) async throws -> [Float]? {
        let rate = Double(SpeechEngine.sampleRate)
        var speech: [Float] = []
        for turn in turns.sorted(by: { $0.end - $0.start > $1.end - $1.start }) where Double(speech.count) < 20 * rate {
            let first = max(0, Int(turn.start * rate)), last = min(samples.count, Int(turn.end * rate))
            if first < last { speech += samples[first..<last] }
        }
        guard Double(speech.count) >= 2 * rate else { return nil }
        return try await embedder.embed(audio: Array(speech.prefix(Int(20 * rate))))
    }
}
