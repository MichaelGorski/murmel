import AVFoundation

/// Compressed sound files.
public enum SoundFile {
    /// Writes one channel per track. The tracks are bare 16 bit samples; a shorter one ends in silence.
    static func write(_ tracks: [Data], to url: URL, bitRate: Int = 48_000) throws {
        let file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: SpeechEngine.sampleRate, AVNumberOfChannelsKey: tracks.count,
                AVEncoderBitRateKey: bitRate,
            ])
        let count = (tracks.map(\.count).max() ?? 0) / 2, size = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(size)) else { return }
        for start in stride(from: 0, to: count, by: size) {
            let length = min(size, count - start)
            buffer.frameLength = AVAudioFrameCount(length)
            for (channel, data) in tracks.enumerated() {
                let samples = WaveFile.samples(pcm: data.dropFirst(2 * start).prefix(2 * length))
                let target = buffer.floatChannelData![channel]
                for index in 0..<length { target[index] = index < samples.count ? samples[index] : 0 }
            }
            try file.write(from: buffer)
        }
        file.close()
    }

    /// The whole file as 16 kHz mono.
    static func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url), resampler = Resampler(sampleRate: file.processingFormat.sampleRate)
        var samples: [Float] = []
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 16) else { return [] }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            samples += resampler.convert(buffer.withUnsafeAudioBufferList { Resampler.mixdown($0) })
        }
        return samples
    }
}
