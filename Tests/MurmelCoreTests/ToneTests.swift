import Foundation
import Testing
@testable import MurmelCore

@Test func theSoundsAreShortAndQuiet() {
    for tone in Chime.allCases {
        let samples = tone.samples
        #expect((800...6_400).contains(samples.count))  // 0.05 to 0.4 seconds
        let loudest = samples.map(abs).max() ?? 1
        #expect(loudest > 0.05 && loudest < 0.3)
        // Without a click at the start or the end.
        #expect(abs(samples.first ?? 1) < 0.01 && abs(samples.last ?? 1) < 0.01)
        #expect(tone.wave.starts(with: Data("RIFF".utf8)))
    }
    #expect(Set(Chime.allCases.map(\.samples)).count == Chime.allCases.count)
}
