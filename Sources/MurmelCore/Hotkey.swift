import Foundation

/// Decides when a dictation starts and ends. Holding the key records until it is released; a short tap, or two in a
/// row, records hands-free until the next tap.
public struct Hotkey: Sendable {
    public enum Event: Sendable {
        case down, up
        /// Any other key. The hotkey also types characters such as "@" and "€" on a German keyboard.
        case otherKey
        case escape
        /// A click on the bar, the shortcut for hands-free, or Space while fn is held.
        case toggle
    }

    public enum Action: Sendable {
        case start, finish
        /// The user threw the dictation away and may want it back.
        case cancel
        /// It was never meant as a dictation.
        case discard
    }

    public enum State: Sendable, Equatable {
        case idle
        case holding(since: TimeInterval)
        case handsFree
        /// The key is down again during a hands-free dictation.
        case ending
    }

    /// A press shorter than this is a tap.
    public static let tapLimit: TimeInterval = 0.3
    /// A special character is typed within this time. Later, a touched key must not throw away what was said.
    static let characterLimit: TimeInterval = 1

    /// Other apps want two taps for hands-free. The second one belongs to the first.
    public static let doubleTapLimit: TimeInterval = 0.5

    public private(set) var state = State.idle
    private var tapped = -TimeInterval.infinity

    public init() {}

    /// `time` is in seconds on any clock that never runs backwards.
    public mutating func handle(_ event: Event, at time: TimeInterval) -> Action? {
        switch (state, event) {
        case (.idle, .down):
            state = .holding(since: time)
            return .start
        case (.idle, .toggle):
            state = .handsFree
            return .start
        case (.idle, _):
            return nil
        case (_, .escape):
            state = .idle
            return .cancel
        case (.holding, .toggle):
            state = .handsFree
            return nil
        case (_, .toggle):
            state = .idle
            return .finish

        case (.holding(let since), .up) where time - since < Self.tapLimit:
            state = .handsFree
            tapped = time
            return nil
        case (.holding, .up), (.holding, .down):  // a second press means that the release got lost
            state = .idle
            return .finish
        case (.holding(let since), .otherKey) where time - since < Self.characterLimit:
            state = .idle
            return .discard
        case (.holding, .otherKey):
            return nil

        case (.handsFree, .down) where time - tapped < Self.doubleTapLimit:
            return nil
        case (.handsFree, .down):
            state = .ending
            return nil
        case (.handsFree, _):
            return nil

        case (.ending, .otherKey):
            state = .handsFree
            return nil
        case (.ending, _):
            state = .idle
            return .finish
        }
    }
}
