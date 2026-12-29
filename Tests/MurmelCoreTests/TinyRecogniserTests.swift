import Foundation
import Testing
@testable import MurmelCore

private let rate = SpeechEngine.sampleRate
private func tone(_ seconds: Double, _ volume: Float = 0.2) -> [Float] {
    (0..<Int(seconds * Double(rate))).map { volume * sin(Float($0) * 0.2) }
}

private func languages(_ current: String, _ heard: (german: Float, english: Float)...) -> String {
    TinyRecogniser.languages(after: current, heard: heard.map { ["de": $0.german, "en": $0.english] }).joined(separator: " ")
}

@Test func theLanguageChangesOnlyWhenItIsClear() {
    #expect(languages("de", (0.02, 0.95)) == "en")
    #expect(languages("en", (0.8, 0.01)) == "de")
    // Two real German recordings sounded like this.
    #expect(languages("de", (0.017, 0.055)) == "de")
    #expect(languages("de", (0.049, 0.104)) == "de")
    // Silence, and a sound that is no language.
    #expect(languages("en", (0, 0)) == "en")
    #expect(languages("en", (0.004, 0.0001)) == "en")
    #expect(TinyRecogniser.languages(after: "en", heard: [[:]]) == ["en"])
    #expect(TinyRecogniser.languages(after: "en", heard: []) == [])
}

@Test func anUnclearPieceGoesWithItsNeighbours() {
    #expect(languages("de", (0.9, 0.01), (0.01, 0.95), (0.95, 0.01)) == "de en de")
    // The first words after a change are often hard to tell.
    #expect(languages("en", (0.01, 0.95), (0.4, 0.2), (0.95, 0.01)) == "en de de")
    #expect(languages("en", (0.4, 0.2), (0.6, 0.1), (0.5, 0.1)) == "de de de")
    #expect(languages("de", (0.9, 0.01), (0.1, 0.3), (0.9, 0.01)) == "de de de")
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
    // The end of a sentence after a breath: the longer pause is the better place to cut.
    let breath = [Float](repeating: 0, count: rate * 3 / 10), pieces = TinyRecogniser.pieces(tone(4) + breath + tone(1) + pause + tone(4))
    #expect(pieces.count == 2 && abs(pieces[0].upperBound - (5 * rate + rate * 11 / 20)) <= rate / 5)
}

@Test func aSoftVoiceAndANoisyRoomAreNoPause() {
    let pause = [Float](repeating: 0, count: rate / 2)
    #expect(TinyRecogniser.pieces(tone(4) + pause + tone(4, 0.012)).count == 2)
    #expect(TinyRecogniser.pieces(tone(3) + tone(0.5, 0.01) + tone(3)).count == 2)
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

/// Needs the models and the voices of macOS, like the app itself.
@Test(.enabled(if: SpeechEngine.Model.tiny.isInstalled())) func aShortWordOfTheOtherLanguageIsNotLost() async throws {
    func say(_ voice: String, _ text: String) throws -> [Float] {
        let file = FileManager.default.temporaryDirectory.appending(path: "say-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = try Process.run(URL(filePath: "/usr/bin/say"), arguments: ["-v", voice, "-o", file.path, "--data-format=LEI16@16000", text])
        process.waitUntilExit()
        let data = try Data(contentsOf: file), start = try #require(data.range(of: Data("data".utf8))).upperBound + 4
        return WaveFile.samples(pcm: Data(data[start...]))
    }
    let engine = try await SpeechEngine(.tiny)
    #expect(try await engine.transcribe(say("Samantha", "Please send me the new version of the website.")).contains("website"))
    #expect(try await engine.transcribe(say("Anna", "Ja.")).hasPrefix("Ja"))
    let mixed = try say("Anna", "Ich schicke dir morgen die neue Version.") + [Float](repeating: 0, count: 8_000) + say("Samantha", "Please tell me what you think about the colors.")
    let words = try await engine.words(mixed, speech: [0...Double(mixed.count) / 16_000])
    #expect(words.first?.text == "Ich" && words.last?.text == "colors.")
    #expect(zip(words, words.dropFirst()).allSatisfy { $0.start <= $1.start } && words.last!.end <= Double(mixed.count) / 16_000 + 0.5)
}
