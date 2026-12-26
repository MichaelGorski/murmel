import AVFoundation
import AppKit
import MurmelCore
import Synchronization
import os

/// Hold the key, speak, release: records, transcribes, cleans up and inserts.
@MainActor final class DictationController {
    private let keys = KeyMonitor()
    private let pill = Pill()
    private let engines: Engines
    private let log = DictationLog()
    private let onAdded: (Dictation) -> Void

    /// Every recording has its own buffer, so that a quick next one cannot touch the one before.
    private final class Take: Sendable {
        let samples = Mutex<[Float]>([])
    }
    private var current: (take: Take, microphone: Microphone)?
    /// Dictations are written in the order they were spoken.
    private var lastJob: Task<Void, Never>?
    private var lastInsertion: (app: pid_t, time: TimeInterval)?
    private var lastSpeech: TimeInterval = 0
    /// A hands-free dictation ends by itself after this long without speech.
    private static let silenceLimit: TimeInterval = 60

    init(engines: Engines, onAdded: @escaping (Dictation) -> Void) {
        self.engines = engines
        self.onAdded = onAdded
        keys.onAction = { [weak self] in self?.perform($0) }
    }

    /// Returns false while macOS does not allow Murmel to notice the key.
    func listen() -> Bool { keys.start() }

    private func perform(_ action: Hotkey.Action) {
        switch action {
        case .start: start()
        case .finish: finish()
        case .cancel, .discard:
            current?.microphone.stop()
            current = nil
            pill.hide()
        }
    }

    private func start() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            keys.reset()
            return pill.show(.message("Murmel may not use the microphone yet"))
        }
        let take = Take()
        let microphone = Microphone { [weak self] samples, _ in
            take.samples.withLock { $0 += samples }
            let level = Loudness.level(samples)
            Task { @MainActor in self?.show(level: level) }
        }
        do {
            try microphone.start()
            current = (take, microphone)
            lastSpeech = ProcessInfo.processInfo.systemUptime
            pill.show(.recording(handsFree: false), after: .milliseconds(180))
        } catch {
            keys.reset()
            pill.show(.message(error.localizedDescription))
        }
    }

    private func show(level: Float) {
        pill.model.add(level: level)
        guard current != nil, keys.isHandsFree else { return }
        if pill.model.content == .recording(handsFree: false) { pill.show(.recording(handsFree: true)) }
        let now = ProcessInfo.processInfo.systemUptime
        if level > 0.2 { lastSpeech = now }
        // Forgotten, or started by a stray tap.
        if now - lastSpeech > Self.silenceLimit {
            keys.reset()
            finish(isForgotten: true)
        }
    }

    private func finish(isForgotten: Bool = false) {
        guard let (take, microphone) = current else { return }
        current = nil
        pill.show(.working)
        // After a minute of silence nobody knows any more where the text belongs. Then it is only copied.
        let app = isForgotten ? nil : NSWorkspace.shared.frontmostApplication
        let previous = lastJob
        lastJob = Task {
            // The last buffer is still on its way, and people let go of the key a little early.
            try? await Task.sleep(for: .milliseconds(200))
            microphone.stop()
            await previous?.value
            await write(take.samples.withLock { $0 }, into: app)
        }
    }

    /// `app` was in front when the user stopped speaking.
    private func write(_ samples: [Float], into app: NSRunningApplication?) async {
        guard Loudness.containsSpeech(samples) else { return hidePill() }
        let raw: String
        do {
            raw = try await engines.speech().transcribe(samples)
        } catch {
            Logger(subsystem: "Murmel", category: "dictation").error("\(error.localizedDescription)")
            let kept = (try? DictationSounds().save(samples, for: .now)) != nil
            return pill.show(.message(kept ? "Not transcribed. The recording is saved." : "Not transcribed"))
        }
        guard !raw.isEmpty else {
            // A cough is not worth a message, a sentence is.
            guard samples.count > 3 * SpeechEngine.sampleRate, (try? DictationSounds().save(samples, for: .now)) != nil else { return hidePill() }
            return pill.show(.message("No words recognised. The recording is saved."))
        }
        var text = raw
        if let engine = try? await engines.cleanup() { text = await Cleanup.run(raw, words: WordList.spellings(WordList().entries()), on: engine) }

        let entry = Dictation(date: .now, app: app?.localizedName, raw: raw, text: text)
        do { try log.add(entry) } catch {
            Logger(subsystem: "Murmel", category: "dictation").error("History: \(error.localizedDescription)")
        }
        onAdded(entry)

        // Working on a long text takes a moment. If the user is somewhere else by then, the text must not land there.
        if app == nil || NSWorkspace.shared.frontmostApplication != app {
            TextInserter.copy(text)
            return pill.show(.message("Copied. Press ⌘V"))
        }
        if await TextInserter.insert(continues(in: app) ? " " + text : text) {
            hidePill()
        } else {
            pill.show(.message("Copied. Press ⌘V"))
        }
        lastInsertion = app.map { ($0.processIdentifier, ProcessInfo.processInfo.systemUptime) }
    }

    /// True when the cursor still stands right behind the previous dictation.
    private func continues(in app: NSRunningApplication?) -> Bool {
        guard let lastInsertion, lastInsertion.app == app?.processIdentifier else { return false }
        return keys.lastInput < lastInsertion.time && ProcessInfo.processInfo.systemUptime - lastInsertion.time < 120
    }

    /// The next dictation may already be running.
    private func hidePill() {
        if current == nil { pill.hide() }
    }
}
