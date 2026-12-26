import MurmelCore
import SwiftUI

/// What becomes of the words that are being spoken.
enum Purpose: Equatable {
    /// They go to the cursor.
    case text
    /// They say what should happen to the selected text.
    case command
    case note(Note.ID)
}

/// What the bar on the edge of the screen shows.
@MainActor @Observable final class BarModel {
    enum Content: Equatable {
        case resting
        case recording
        case working(String)
        case message(String)
    }

    struct Action: Identifiable {
        let title: String
        let run: () -> Void
        var id: String { title }
    }

    private(set) var content = Content.resting
    private(set) var actions: [Action] = []
    /// Loudness of the last moments, 0 to 1, newest last.
    private(set) var levels = [Float](repeating: 0, count: 18)
    /// What the microphone is on for; nil while it is off.
    var purpose: Purpose?
    /// Nothing else may take the place of the sign and the buttons of a recording.
    var isRecording: Bool { purpose != nil }
    var isHandsFree = false
    var isPaused = false
    /// Seconds recorded so far.
    var seconds: TimeInterval = 0
    /// The pointer is over the bar.
    var isHovered = false

    @ObservationIgnored private var pending: Task<Void, Never>?

    func add(level: Float) {
        levels.removeFirst()
        levels.append(level)
    }

    /// `delay` keeps the bar quiet when the key was only pressed to type a character such as "@".
    func show(_ content: Content, after delay: Duration = .zero) {
        if content != .recording, isRecording { return }
        pending?.cancel()
        pending = nil
        guard delay > .zero else { return set(content) }
        pending = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { set(content) }
        }
    }

    /// Goes away by itself, but not while the pointer is on it.
    func tell(_ text: String, actions: [Action] = [], for time: Duration = .seconds(4)) {
        guard !isRecording else { return }
        pending?.cancel()
        set(.message(text))
        self.actions = actions.map { action in
            Action(title: action.title) { [weak self] in
                self?.rest()
                action.run()
            }
        }
        pending = Task {
            try? await Task.sleep(for: time)
            while isHovered, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { set(.resting) }
        }
    }

    /// Says something in the middle of a recording. After that, its sign and its buttons are back.
    func interrupt(_ text: String, for time: Duration = .seconds(3)) {
        let recording = content
        pending?.cancel()
        set(.message(text))
        pending = Task {
            try? await Task.sleep(for: time)
            if !Task.isCancelled { set(recording) }
        }
    }

    func rest() {
        guard !isRecording else { return }
        pending?.cancel()
        set(.resting)
    }

    private func set(_ content: Content) {
        if content == .recording, self.content != content { levels = levels.map { _ in 0 } }
        actions = []
        self.content = content
    }
}
