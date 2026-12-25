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
    // Only the last buffer: here the second channel.
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1)!
    buffer.frameLength = 1
    buffer.floatChannelData![0][0] = 1
    buffer.floatChannelData![1][0] = 0.25
    #expect(Resampler.mixdown(buffer.audioBufferList, onlyLast: true) == [0.25])
}

@Test func processListIsReadable() {
    #expect(CoreAudioObject.processes().allSatisfy { $0.pid > 0 })
}

@MainActor @Test func recordingIsOpenedAgainUntilItWorks() async throws {
    struct Broken: Error {}
    var problems: [Bool] = [], attempts = 0
    let reopening = Reopening(pauses: [.milliseconds(1), .milliseconds(1)]) { problems.append($0 != nil) }
    reopening.begin {
        attempts += 1
        if attempts < 5 { throw Broken() }
    }
    for _ in 0..<200 where problems.last != false { try await Task.sleep(for: .milliseconds(5)) }
    #expect(attempts == 5)
    #expect(problems == [true, false])  // one message, then the all-clear

    reopening.begin { attempts += 1 }
    reopening.cancel()
    try await Task.sleep(for: .milliseconds(20))
    #expect(attempts == 5)
}
