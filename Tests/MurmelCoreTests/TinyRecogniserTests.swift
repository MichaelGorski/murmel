import Foundation
import Testing
@testable import MurmelCore

private let rate = SpeechEngine.sampleRate
private func tone(_ seconds: Double, _ volume: Float = 0.2) -> [Float] {
    (0..<Int(seconds * Double(rate))).map { volume * sin(Float($0) * 0.2) }
}

@Test func theLanguageChangesOnlyWhenItIsClear() {
    func next(_ current: String, _ german: Float, _ english: Float) -> String {
        TinyRecogniser.language(after: current, heard: ["de": german, "en": english])
    }
    #expect(next("de", 0.02, 0.95) == "en")
    #expect(next("en", 0.8, 0.01) == "de")
    // Two real German recordings sounded like this.
    #expect(next("de", 0.017, 0.055) == "de")
    #expect(next("de", 0.049, 0.104) == "de")
    // Little of both, because it sounds like a third language: the share counts.
    #expect(next("de", 0.001, 0.2) == "en")
    #expect(TinyRecogniser.language(after: "en", heard: [:]) == "en")
    #expect(next("en", 0, 0) == "en")
}

@Test func speechIsCutAtPausesOnly() {
    let pause = [Float](repeating: 0, count: rate / 2)
    let sound = tone(3) + pause + tone(4) + pause + tone(2.5)
    let pieces = TinyRecogniser.pieces(sound)
    #expect(pieces.count == 3)
    // Nothing may get lost between two pieces.
    #expect(pieces.first?.lowerBound == 0 && pieces.last?.upperBound == sound.count)
    #expect(zip(pieces, pieces.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
    #expect(abs(pieces[0].upperBound - (3 * rate + rate / 4)) <= rate / 10)
    #expect(TinyRecogniser.pieces(tone(12)) == [0..<12 * rate])
    #expect(TinyRecogniser.pieces([]) == [0..<0])
    #expect(TinyRecogniser.pieces(tone(0.05)) == [0..<rate / 20])
}

@Test func shortPiecesStayWithTheirNeighbour() {
    let pause = [Float](repeating: 0, count: rate / 2)
    // "Ja." and a sentence, a sentence and "Danke."
    #expect(TinyRecogniser.pieces(tone(0.5) + pause + tone(4)).count == 1)
    #expect(TinyRecogniser.pieces(tone(4) + pause + tone(0.5)).count == 1)
    // A noisy room.
    let noise = tone(0.5, 0.01)
    #expect(TinyRecogniser.pieces(tone(3) + noise + tone(3)).count == 2)
}

@Test func aModelThatIsMissingOrBrokenIsNamed() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "models-\(UUID())", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    for model in SpeechEngine.Model.allCases {
        #expect(!model.isInstalled(in: folder))
        await #expect(throws: SpeechEngine.Failure.self) { try await SpeechEngine(model, modelsFolder: folder) }
    }
    let tiny = folder.appending(path: "tinyasr/models", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tiny, withIntermediateDirectories: true)
    for file in ["fr-de.tzf", "en-es-it-pt.tzf", "tinylid.bin", "silero_vad.onnx"] { try Data("no model".utf8).write(to: tiny.appending(path: file)) }
    await #expect { try await SpeechEngine(.tiny, modelsFolder: folder) } throws: { $0.localizedDescription.contains("fr-de.tzf") }
}
