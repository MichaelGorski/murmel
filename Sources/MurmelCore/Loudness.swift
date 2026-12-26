import Accelerate
import Foundation

public enum Loudness {
    /// 0 for silence to 1 for loud speech, on the logarithmic scale of the ear.
    public static func level(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let decibels = 20 * log10(max(vDSP.rootMeanSquare(samples), 1e-7))
        return min(max((decibels + 55) / 40, 0), 1)
    }

    /// False for an accidental press and for a silent room; speech models invent words there.
    public static func containsSpeech(_ samples: [Float]) -> Bool {
        let window = SpeechEngine.sampleRate / 10
        guard samples.count >= 3 * window else { return false }
        let loud = stride(from: 0, to: samples.count - window, by: window).count {
            vDSP.rootMeanSquare(samples[$0..<$0 + window]) > 0.003  // -50 dB
        }
        return loud >= 2
    }

    /// False where the recording is silent. Speech models sometimes invent a "Thank you" there.
    static func isAudible(_ samples: [Float], from start: TimeInterval, to end: TimeInterval) -> Bool {
        let rate = Double(SpeechEngine.sampleRate)
        let first = max(0, Int((start - 0.1) * rate)), last = min(samples.count, Int((end + 0.1) * rate))
        return first < last && vDSP.maximumMagnitude(samples[first..<last]) > 0.004
    }
}

/// 16 kHz mono, 16 bit.
public enum WaveFile {
    public static func data(_ samples: [Float]) -> Data {
        let body = pcm(samples)
        var data = Data("RIFF".utf8)
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(UInt32(36 + body.count))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(16)
        append(1 | 1 << 16)  // PCM, one channel
        append(UInt32(SpeechEngine.sampleRate))
        append(UInt32(SpeechEngine.sampleRate * 2))
        append(2 | 16 << 16)  // bytes per frame, bits per sample
        data.append(contentsOf: "data".utf8)
        append(UInt32(body.count))
        return data + body
    }

    /// Bare 16 bit samples.
    public static func pcm(_ samples: [Float]) -> Data {
        samples.map { Int16(max(-1, min(1, $0)) * 32_767).littleEndian }.withUnsafeBytes { Data($0) }
    }

    public static func samples(pcm data: Data) -> [Float] {
        data.withUnsafeBytes { raw in
            (0..<raw.count / 2).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32_767 }
        }
    }
}
