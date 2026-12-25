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
        case .cancel:
            current?.microphone.stop()
            current = nil
            pill.hide()
        }
    }

    private func start() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            pill.show(.message("Murmel may not use the microphone yet"))
            return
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
            pill.show(.recording(handsFree: false), after: .milliseconds(180))
        } catch {
            pill.show(.message(error.localizedDescription))
        }
    }

    private func show(level: Float) {
        pill.model.add(level: level)
        if current != nil, keys.isHandsFree, pill.model.content == .recording(handsFree: false) {
            pill.show(.recording(handsFree: true))
        }
    }

    private func finish() {
        guard let (take, microphone) = current else { return }
        current = nil
        pill.show(.working)
        let previous = lastJob
        lastJob = Task {
            // The last buffer is still on its way, and people let go of the key a little early.
            try? await Task.sleep(for: .milliseconds(200))
            microphone.stop()
            await previous?.value
            await write(take.samples.withLock { $0 })
        }
    }

    private func write(_ samples: [Float]) async {
        guard Loudness.containsSpeech(samples) else { return hidePill() }
        let app = NSWorkspace.shared.frontmostApplication
        let raw: String
        do {
            raw = try await engines.speech().transcribe(samples)
        } catch {
            Logger(subsystem: "Murmel", category: "dictation").error("\(error.localizedDescription)")
            let kept = (try? RescuedAudio.save(samples)) != nil
            return pill.show(.message(kept ? "Not transcribed. The recording is saved." : "Not transcribed"))
        }
        guard !raw.isEmpty else { return hidePill() }
        var text = raw
        if let engine = try? await engines.cleanup() { text = await Cleanup.run(raw, words: WordList().words(), on: engine) }

        let entry = Dictation(date: .now, app: app?.localizedName, raw: raw, text: text)
        do { try log.add(entry) } catch {
            Logger(subsystem: "Murmel", category: "dictation").error("History: \(error.localizedDescription)")
        }
        onAdded(entry)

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
