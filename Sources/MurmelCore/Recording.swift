import Foundation
import Synchronization

/// Writes one track to disk while it is recorded, so that a crash costs nothing but the last moment. Both tracks run on
/// the same clock: where the sound was interrupted, silence is filled in.
public final class TrackWriter: Sendable {
    private struct State {
        let handle: FileHandle
        var start: TimeInterval
        var count = 0
    }
    private let state: Mutex<State>

    /// `start` is the host time in seconds at which the meeting began.
    public init(_ file: URL, start: TimeInterval) throws {
        try Data().write(to: file)
        state = Mutex(State(handle: try FileHandle(forWritingTo: file), start: start))
    }

    /// Cuts a pause out: what comes next follows right after what was there before.
    public func skip(_ seconds: TimeInterval) { state.withLock { $0.start += seconds } }

    /// Returns the seconds since the start at which these samples begin.
    @discardableResult public func append(_ samples: [Float], at time: TimeInterval) throws -> TimeInterval {
        try state.withLock { state in
            let rate = Double(SpeechEngine.sampleRate)
            let missing = Int((time - state.start) * rate) - state.count
            if missing > SpeechEngine.sampleRate / 10 {
                // In pieces, because a pause can be long.
                for offset in stride(from: 0, to: missing, by: 1 << 20) {
                    try state.handle.write(contentsOf: Data(count: 2 * min(1 << 20, missing - offset)))
                }
                state.count += missing
            }
            let offset = Double(state.count) / rate
            try state.handle.write(contentsOf: WaveFile.pcm(samples))
            state.count += samples.count
            return offset
        }
    }

    public func close() throws {
        try state.withLock { try $0.handle.close() }
    }
}

/// Writes down one track while people speak. The result is a preview; the final transcript replaces it.
public actor LiveCaptions {
    public typealias Transcribe = @Sendable ([Float]) async throws -> String

    private let speaker: Int
    private let transcribe: Transcribe
    private let onTurn: @Sendable (Turn) async -> Void
    private var pending: [Float] = []
    private var start: TimeInterval = 0
    private var heardSpeech = false

    private static let rate = SpeechEngine.sampleRate

    public init(speaker: Int, transcribe: @escaping Transcribe, onTurn: @escaping @Sendable (Turn) async -> Void) {
        self.speaker = speaker
        self.transcribe = transcribe
        self.onTurn = onTurn
    }

    public func add(_ samples: [Float], at offset: TimeInterval) async {
        if pending.isEmpty { start = offset }
        pending += samples
        if !heardSpeech {
            heardSpeech = Loudness.containsSpeech(pending)
            // Keeps a little of the silence, so that the first sound is complete.
            let surplus = pending.count - Self.rate
            if !heardSpeech, surplus > 0 {
                pending.removeFirst(surplus)
                start += Double(surplus) / Double(Self.rate)
            }
        }
        guard heardSpeech else { return }
        let isPause = pending.count > 2 * Self.rate && !Loudness.containsSpeech(Array(pending.suffix(Self.rate * 7 / 10)))
        if isPause || pending.count > 28 * Self.rate { await finish() }
    }

    /// Writes down what is left.
    public func finish() async {
        let samples = pending, start = start
        pending = []
        defer { heardSpeech = false }
        guard heardSpeech, let text = try? await transcribe(samples), !text.isEmpty else { return }
        await onTurn(Turn(id: 0, speaker: speaker, start: start, end: start + Double(samples.count) / Double(Self.rate), text: text))
    }
}
