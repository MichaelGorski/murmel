import Foundation
import WhisperBridge

/// A Whisper model in the ggml format, on the GPU. Belongs to one actor, because it does one thing at a time.
final class WhisperRecogniser {
    struct Failure: Error {}

    private let model: UnsafeMutableRawPointer

    init(_ file: URL) throws {
        guard let model = murmel_whisper_open(file.path) else { throw Failure() }
        self.model = model
    }

    deinit { murmel_whisper_close(model) }

    /// Every word with its time. The language is detected.
    func words(_ samples: [Float]) throws -> [Word] {
        // Whisper leaves out anything shorter than a second.
        let sound = samples + [Float](repeating: 0, count: max(0, SpeechEngine.sampleRate * 5 / 4 - samples.count))
        guard murmel_whisper_run(model, sound, Int32(sound.count)) else { throw Failure() }
        return Self.joined((0..<murmel_whisper_segments(model)).compactMap { index in
            guard let text = murmel_whisper_text(model, index) else { return nil }
            return (Array(UnsafeRawBufferPointer(start: text, count: strlen(text))),
                Double(murmel_whisper_start(model, index)) / 100, Double(murmel_whisper_end(model, index)) / 100)
        })
    }

    /// A piece without a space at its start belongs to the word before; even a letter can be cut in two.
    static func joined(_ pieces: [(bytes: [UInt8], start: TimeInterval, end: TimeInterval)]) -> [Word] {
        var words: [(bytes: [UInt8], start: TimeInterval, end: TimeInterval)] = []
        for piece in pieces where !piece.bytes.isEmpty {
            if piece.bytes[0] != UInt8(ascii: " "), let last = words.indices.last {
                words[last].bytes += piece.bytes
                words[last].end = piece.end
            } else {
                words.append(piece)
            }
        }
        return words.map { Word(String(decoding: $0.bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), $0.start, $0.end) }
            .filter { !$0.text.isEmpty }
    }
}
