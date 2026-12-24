import AVFoundation
import MurmelCore

// Usage: murmel-bench audio <nano|large> <folder with .wav files and optional *.trans.txt references>
let arguments = CommandLine.arguments
guard arguments.count == 4, arguments[1] == "audio", let model = SpeechEngine.Model(rawValue: arguments[2]) else {
    print("usage: murmel-bench audio <nano|large> <folder>")
    exit(2)
}
let folder = URL(filePath: arguments[3], directoryHint: .isDirectory)

func samples(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    guard file.processingFormat.sampleRate == Double(SpeechEngine.sampleRate), file.processingFormat.channelCount == 1,
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
    else { throw CocoaError(.fileReadCorruptFile) }
    try file.read(into: buffer)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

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
let engine = try await SpeechEngine(model)
print("loaded \(model.rawValue) in \(clock.now - loadStart)")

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
