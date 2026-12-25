import Foundation

/// Cuts the silence out of a long recording. The speech model places words badly around long pauses, and one track of
/// a meeting is silent whenever the other side talks.
struct SpeechChunks {
    struct Chunk {
        var samples: [Float] = []
        /// Where each piece starts in the chunk and in the recording, and how long it is; all in seconds.
        var pieces: [(here: TimeInterval, there: TimeInterval, length: TimeInterval)] = []
    }

    /// The length of audio the speech model hears at once is 35 s.
    static let limit: TimeInterval = 32
    private static let margin: TimeInterval = 0.25
    private static let gap: TimeInterval = 0.4
    private static let rate = Double(SpeechEngine.sampleRate)

    /// `speech` may overlap and be unsorted.
    static func cut(_ samples: [Float], speech: [ClosedRange<TimeInterval>]) -> [Chunk] {
        var regions: [ClosedRange<TimeInterval>] = []
        let end = Double(samples.count) / rate
        for range in speech.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let padded = max(0, range.lowerBound - margin)...max(0, min(end, range.upperBound + margin))
            if let last = regions.last, padded.lowerBound - last.upperBound < gap {
                regions[regions.count - 1] = last.lowerBound...max(last.upperBound, padded.upperBound)
            } else {
                regions.append(padded)
            }
        }
        var chunks: [Chunk] = []
        for region in regions {
            let length = region.upperBound - region.lowerBound
            var chunk = chunks.last ?? Chunk()
            let used = Double(chunk.samples.count) / rate
            if chunks.isEmpty || used + gap + length > limit {
                chunks.append(Chunk())
                chunk = Chunk()
            } else {
                chunk.samples += [Float](repeating: 0, count: Int(gap * rate))
            }
            chunk.pieces.append((Double(chunk.samples.count) / rate, region.lowerBound, length))
            chunk.samples += samples[Int(region.lowerBound * rate)..<min(samples.count, Int(region.upperBound * rate))]
            chunks[chunks.count - 1] = chunk
        }
        return chunks
    }

    /// Moves a word from the time in the chunk to the time in the recording.
    static func restore(_ word: Word, in chunk: Chunk) -> Word {
        let middle = (word.start + word.end) / 2
        guard let piece = chunk.pieces.last(where: { $0.here <= middle }) ?? chunk.pieces.first else { return word }
        func move(_ time: TimeInterval) -> TimeInterval { piece.there + min(max(time - piece.here, 0), piece.length) }
        return Word(word.text, move(word.start), move(word.end))
    }
}
