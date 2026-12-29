import AVFoundation
import MurmelCore

func samples(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    guard file.processingFormat.sampleRate == Double(SpeechEngine.sampleRate), file.processingFormat.channelCount == 1,
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
    else { throw CocoaError(.fileReadCorruptFile) }
    try file.read(into: buffer)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

/// One of the app's own models by name, or the file of a Whisper model.
func speech(_ model: String) async throws -> SpeechEngine {
    if let model = SpeechEngine.Model(rawValue: model) { return try await SpeechEngine(model) }
    return try SpeechEngine(file: URL(filePath: model))
}

func benchAudio(_ model: String, _ folder: URL) async throws {
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    var references: [String: String] = [:]
    for file in files where file.lastPathComponent.hasSuffix(".trans.txt") {
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2 { references[String(parts[0])] = String(parts[1]) }
        }
    }

    let clock = ContinuousClock()
    let loadStart = clock.now
    let engine = try await speech(model)
    print("loaded \(model) in \(clock.now - loadStart)")

    var errors = 0, words = 0
    for file in files where file.pathExtension == "wav" {
        let audio = try samples(file)
        _ = try await engine.transcribe(audio)  // the first run warms the Neural Engine
        let start = clock.now
        let text = try await engine.transcribe(audio)
        let took = clock.now - start
        let name = file.deletingPathExtension().lastPathComponent
        var note = ""
        if let reference = references[name] {
            let count = WordErrors.count(reference: reference, heard: text)
            errors += count
            words += WordErrors.words(reference).count
            note = "errors \(count)/\(WordErrors.words(reference).count)"
        }
        let length = Double(audio.count) / Double(SpeechEngine.sampleRate)
        print("\(name) \(length.formatted(.number.precision(.fractionLength(1))))s took \(took) \(note)\n  \(text)")
    }
    if words > 0 { print("word errors: \(errors)/\(words)") }
}
