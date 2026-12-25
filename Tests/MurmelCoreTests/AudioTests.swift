import AVFoundation
import Testing
@testable import MurmelCore

@Test func resamplingKeepsLengthAndPitch() {
    let rate = 48_000.0
    let tone = (0..<48_000).map { Float(sin(2 * .pi * 440 * Double($0) / rate)) }
    let resampler = Resampler(sampleRate: rate)
    // In small buffers, as the microphone delivers them.
    let result = stride(from: 0, to: tone.count, by: 1024).flatMap { resampler.convert(Array(tone[$0..<min($0 + 1024, tone.count)])) }
    #expect(abs(result.count - 16_000) < 100)
    let crossings = zip(result, result.dropFirst()).count { $0 < 0 && $1 >= 0 }
    #expect(abs(crossings - 440) < 6)
}

@Test func mixdownAveragesInterleavedAndSeparateChannels() {
    func mix(interleaved: Bool) -> [Float] {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: interleaved)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2)!
        buffer.frameLength = 2
        for frame in 0..<2 {
            for channel in 0..<2 {
                let value: Float = channel == 0 ? 0.5 : (frame == 0 ? 0.5 : -0.5)
                buffer.floatChannelData![interleaved ? 0 : channel][interleaved ? frame * 2 + channel : frame] = value
            }
        }
        return Resampler.mixdown(buffer.audioBufferList)
    }
    #expect(mix(interleaved: true) == [0.5, 0])
    #expect(mix(interleaved: false) == [0.5, 0])
}

@Test func processListIsReadable() {
    #expect(CoreAudioObject.processes().allSatisfy { $0.pid > 0 })
}
