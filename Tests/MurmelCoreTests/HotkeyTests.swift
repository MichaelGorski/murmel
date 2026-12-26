import Foundation
import Testing
@testable import MurmelCore

private func actions(_ events: [(Hotkey.Event, TimeInterval)]) -> [Hotkey.Action?] {
    var hotkey = Hotkey()
    return events.map { hotkey.handle($0.0, at: $0.1) }
}

@Test func holdingRecordsUntilRelease() {
    #expect(actions([(.down, 0), (.up, 2)]) == [.start, .finish])
}

@Test func tapRecordsUntilTheNextTap() {
    #expect(actions([(.down, 0), (.up, 0.1), (.down, 9), (.up, 9.1)]) == [.start, nil, nil, .finish])
}

@Test func typingASpecialCharacterDoesNotDictate() {
    // Right Option and L is "@". The late release must not do anything either.
    #expect(actions([(.down, 0), (.otherKey, 0.1), (.up, 0.2)]) == [.start, .discard, nil])
}

@Test func aKeyTouchedLaterDoesNotThrowTheDictationAway() {
    #expect(actions([(.down, 0), (.otherKey, 5), (.up, 9)]) == [.start, nil, .finish])
}

@Test func typingDuringHandsFreeKeepsRecording() {
    let events: [(Hotkey.Event, TimeInterval)] = [
        (.down, 0), (.up, 0.1), (.otherKey, 1), (.down, 2), (.otherKey, 2.1), (.up, 2.2), (.down, 5), (.up, 5.1),
    ]
    #expect(actions(events) == [.start, nil, nil, nil, nil, nil, nil, .finish])
}

@Test func escapeCancelsEveryRecording() {
    #expect(actions([(.escape, 0)]) == [nil])
    #expect(actions([(.down, 0), (.escape, 1), (.up, 2)]) == [.start, .cancel, nil])
    #expect(actions([(.down, 0), (.up, 0.1), (.escape, 1)]) == [.start, nil, .cancel])
    #expect(actions([(.down, 0), (.up, 0.1), (.down, 1), (.escape, 1.1), (.up, 1.2)]) == [.start, nil, nil, .cancel, nil])
}

@Test func lostReleaseEndsWithTheNextPress() {
    #expect(actions([(.down, 0), (.down, 5), (.up, 5.1), (.down, 6)]) == [.start, .finish, nil, .start])
}

@Test func aClickOnTheBarStartsAndEndsHandsFree() {
    #expect(actions([(.toggle, 0), (.otherKey, 1), (.toggle, 5)]) == [.start, nil, .finish])
    // Started with the bar, ended with the key, and the other way round.
    #expect(actions([(.toggle, 0), (.down, 5), (.up, 5.1)]) == [.start, nil, .finish])
    #expect(actions([(.down, 0), (.up, 0.1), (.toggle, 5)]) == [.start, nil, .finish])
    // While the key is held, it turns into hands-free.
    #expect(actions([(.down, 0), (.toggle, 0.5), (.up, 2), (.toggle, 5)]) == [.start, nil, nil, .finish])
}

@Test func typingIsNotACancelledDictation() {
    #expect(actions([(.down, 0), (.otherKey, 0.2)]) == [.start, .discard])
}

@Test func twoTapsInARowAreHandsFreeToo() {
    // As in other apps. A tap later on ends it.
    #expect(actions([(.down, 0), (.up, 0.1), (.down, 0.3), (.up, 0.4), (.down, 8), (.up, 8.1)]) == [.start, nil, nil, nil, nil, .finish])
}

@Test func spaceWhileHoldingTurnsIntoHandsFree() {
    // fn+Space, let go of both, speak, fn+Space again.
    let events: [(Hotkey.Event, TimeInterval)] = [(.down, 0), (.toggle, 0.1), (.up, 0.2), (.down, 9), (.toggle, 9.1), (.up, 9.2)]
    #expect(actions(events) == [.start, nil, nil, nil, .finish, nil])
}
