import AVFoundation
import AppKit
import MurmelCore
import Synchronization
import os

/// Hold the key, speak, release: records, writes, cleans up and inserts. Also runs what is said about a selected text.
@MainActor @Observable final class DictationController {
    /// The app that gets the text.
    struct Target: Equatable, Sendable {
        let pid: pid_t
        let name: String?
        let bundle: String?

        /// The place of a spoken note, whatever is in front.
        static let murmel = Self(pid: getpid(), name: "Murmel", bundle: "local.murmel")
    }

    /// Everything outside of this class. Tests put in their own.
    struct Tools {
        var transcribe: @Sendable ([Float]) async throws -> String
        var clean: @Sendable (String, [String]) async -> String
        var rewrite: @Sendable (_ text: String, _ instructions: String) async throws -> String
        var command: @Sendable (_ spoken: String, _ selection: String?) async throws -> String
        /// Loads the large model early.
        var prepare: @Sendable () async -> Void
        var composer: @MainActor () -> Composer
        /// Starts the microphone and returns what stops it.
        var record: @MainActor (@escaping SampleHandler) throws -> () -> Void
        var front: @MainActor () -> Target?
        var selection: @MainActor () async -> String?
        var insert: @MainActor (Passage) async -> Bool
        /// False when the note is gone.
        var addToNote: @MainActor (Passage, Note.ID) -> Bool
        var pressReturn: @MainActor () -> Void
        var copy: @MainActor (Passage) -> Void
        var play: @MainActor (Chime) -> Void
        /// Turns the sound of the Mac off and returns what turns it on again.
        var mute: @MainActor () -> (() -> Void)?
        /// How long the sound of a dictation stays, in days.
        var soundDays: @MainActor () -> Int
        /// The last buffer is still on its way when the user lets go, and people let go a little early.
        var tail = Duration.milliseconds(200)
        /// A hands-free dictation ends by itself after this long without speech.
        var silence: TimeInterval = 60
    }

    /// Every recording has its own buffer, so that a quick next one cannot touch the one before.
    private final class Take: Sendable {
        let samples = Mutex<[Float]>([])
        let date: Date
        let purpose: Purpose
        var isCommand: Bool { purpose == .command }
        var note: Note.ID? { if case .note(let id) = purpose { id } else { nil } }
        init(date: Date, purpose: Purpose) {
            self.date = date
            self.purpose = purpose
        }
        var seconds: TimeInterval { Double(samples.withLock { $0.count }) / Double(SpeechEngine.sampleRate) }
    }

    let bar: BarModel
    let keys: KeyMonitor
    /// The notes whose words are being written down.
    private(set) var written: [Note.ID] = []
    /// Called when a spoken note is written, cancelled or failed.
    @ObservationIgnored var onNoteEnd: (Note.ID) -> Void = { _ in }
    @ObservationIgnored private let history: History
    @ObservationIgnored private let tools: Tools
    @ObservationIgnored private var current: (take: Take, stop: () -> Void)?
    @ObservationIgnored private var unmute: (() -> Void)?
    /// Dictations are written in the order they were spoken.
    @ObservationIgnored private var jobs: [(take: Take, task: Task<Void, Never>)] = []
    @ObservationIgnored private var lastInsertion: (app: pid_t, time: TimeInterval)?
    @ObservationIgnored private var lastSpeech: TimeInterval = 0
    /// What the next recording is for.
    @ObservationIgnored private var next = Purpose.text
    @ObservationIgnored private var lastPassage: Passage?
    /// What "Paste last" and "Copy last" are about, also after a new start.
    private var last: Passage? { lastPassage ?? history.dictations.first { $0.state == nil }.map { Passage($0.text) } }
    private struct NoWords: LocalizedError { var errorDescription: String? { "No words recognised" } }
    /// Less than this was a slip of the finger.
    private static let shortest: TimeInterval = 0.5

    init(history: History, bar: BarModel, tools: Tools, keys: KeyMonitor = KeyMonitor()) {
        self.keys = keys
        self.history = history
        self.bar = bar
        self.tools = tools
        keys.onAction = { [weak self] in self?.perform($0) }
        keys.onEscape = { [weak self] in self?.cancelWork() }
        history.write = { [weak self] samples, old in
            guard let self else { return old }
            let new = try await self.write(samples, date: old.date, target: Target(pid: 0, name: old.app, bundle: old.bundle)).dictation
            guard !new.raw.isEmpty else { throw NoWords() }
            return new
        }
    }

    var isRecording: Bool { current != nil }

    // MARK: From the bar and from shortcuts

    /// Starts or ends hands-free.
    func toggle() { keys.handle(.toggle) }
    func cancel() { keys.handle(.escape) }

    /// Editing by voice: hold the shortcut or tap it, like the dictation key.
    func command(_ press: HotkeyCenter.Press) {
        next = press == .down && current == nil ? .command : .text
        keys.handle(shortcut: press)
        next = .text
    }

    /// Hands-free: everything until the next tap belongs to this note, whatever is in front by then.
    func speak(into note: Note.ID) {
        guard current == nil else { return }
        next = .note(note)
        keys.handle(.toggle)
        next = .text
    }

    func isBusy(with note: Note.ID) -> Bool { current?.take.note == note || written.contains(note) }

    func togglePause() {
        guard let (take, stop) = current, keys.isHandsFree else { return }
        if bar.isPaused {
            do {
                current = (take, try listen(take))
                bar.isPaused = false
                lastSpeech = ProcessInfo.processInfo.systemUptime
            } catch { bar.interrupt(error.localizedDescription) }
        } else {
            stop()
            current = (take, {})
            bar.isPaused = true
        }
    }

    func pasteLast() {
        guard let last else { return bar.tell("Nothing dictated yet") }
        Task { if await !tools.insert(last) { bar.tell("Copied. Press ⌘V") } }
    }

    func copyLast() {
        guard let last else { return bar.tell("Nothing dictated yet") }
        tools.copy(last)
        bar.tell("Copied")
    }

    /// Keeps what was said so far when the app quits.
    func stopForQuitting() {
        unmute?()
        current?.stop()
        for take in jobs.map(\.take) + [current?.take].compactMap(\.self) where !take.isCommand {
            let samples = take.samples.withLock { $0 }
            guard Self.isWorthKeeping(samples), history[take.date] == nil else { continue }
            history.keepNow(samples, for: take.date)
            history.add(Dictation(date: take.date, app: nil, raw: "", text: "", seconds: take.seconds, state: .cancelled))
        }
    }

    // MARK: Recording

    private func perform(_ action: Hotkey.Action) {
        switch action {
        case .start: start(next)
        case .finish: finish()
        case .cancel: discard(isWanted: true)
        case .discard: discard(isWanted: false)
        }
    }

    private func start(_ purpose: Purpose) {
        let take = Take(date: history.freeDate(), purpose: purpose)
        do {
            current = (take, try listen(take))
        } catch {
            keys.reset()
            return bar.tell(error.localizedDescription)
        }
        history.stop()
        bar.purpose = purpose
        tools.play(.start)
        unmute = tools.mute()
        lastSpeech = ProcessInfo.processInfo.systemUptime
        bar.isPaused = false
        bar.isHandsFree = keys.isHandsFree
        bar.seconds = 0
        bar.show(.recording, after: keys.isHandsFree ? .zero : .milliseconds(180))
        if take.isCommand || tools.composer().needsRewrite(app: target(of: take)?.bundle) { Task { [tools] in await tools.prepare() } }
    }

    /// Where the words go if they are finished now.
    private func target(of take: Take) -> Target? { take.note == nil ? tools.front() : .murmel }

    private func listen(_ take: Take) throws -> () -> Void {
        try tools.record { [weak self] samples, _ in
            take.samples.withLock { $0 += samples }
            let level = Loudness.level(samples)
            Task { @MainActor in self?.heard(level, take) }
        }
    }

    private func heard(_ level: Float, _ take: Take) {
        guard current?.take === take, !bar.isPaused else { return }
        bar.add(level: level)
        bar.isHandsFree = keys.isHandsFree
        bar.seconds = take.seconds
        let now = ProcessInfo.processInfo.systemUptime
        if level > 0.2 { lastSpeech = now }
        // Forgotten, or started by a stray tap.
        if keys.isHandsFree, now - lastSpeech > tools.silence {
            keys.reset()
            finish(isForgotten: true)
        }
    }

    private func end() -> Take? {
        guard let (take, stop) = current else { return nil }
        current = nil
        unmute?()
        unmute = nil
        bar.purpose = nil
        bar.isPaused = false
        let tail = tools.tail
        Task {
            try? await Task.sleep(for: tail)
            stop()
        }
        return take
    }

    private func discard(isWanted: Bool) {
        guard let take = end() else { return }
        bar.rest()
        defer { if let note = take.note { onNoteEnd(note) } }
        guard isWanted else { return }
        tools.play(.cancel)
        let target = target(of: take)
        Task {
            try? await Task.sleep(for: tools.tail)
            await cancelled(take, target)
        }
    }

    /// What was said is not lost: the bar offers it for a moment, the history for two weeks.
    private func cancelled(_ take: Take, _ target: Target?) async {
        let samples = take.samples.withLock { $0 }
        guard Self.isWorthKeeping(samples) else { return }
        bar.tell("Cancelled", actions: [.init(title: "Undo") { [weak self] in self?.work(on: take, target) }], for: .seconds(6))
        guard !take.isCommand else { return }
        await history.keep(samples, for: take.date)
        // The user may have pressed Undo already.
        if history[take.date] == nil {
            history.add(Dictation(date: take.date, app: target?.name, bundle: target?.bundle, raw: "", text: "", seconds: take.seconds, state: .cancelled))
        }
    }

    private static func isWorthKeeping(_ samples: [Float]) -> Bool {
        Double(samples.count) >= shortest * Double(SpeechEngine.sampleRate) && Loudness.containsSpeech(samples)
    }

    private func finish(isForgotten: Bool = false) {
        guard let take = end() else { return }
        tools.play(.stop)
        // After a minute of silence nobody knows any more where the text belongs. Then it is only copied.
        work(on: take, isForgotten && take.note == nil ? nil : target(of: take))
    }

    // MARK: Writing

    /// How many dictations are being written.
    var waiting: Int { jobs.count }
    private var isWorking: Bool { !jobs.isEmpty }

    private func work(on take: Take, _ target: Target?) {
        bar.show(.working(take.isCommand ? "Editing" : "Writing"))
        let previous = jobs.last?.task
        var job: Task<Void, Never>!
        job = Task {
            try? await Task.sleep(for: tools.tail)
            await previous?.value
            if Task.isCancelled { await cancelled(take, target) }
            else if take.isCommand { await runCommand(take, target) }
            else { await dictate(take, target) }
            jobs.removeAll { $0.task == job }
            if let note = take.note {
                if let index = written.firstIndex(of: note) { written.remove(at: index) }
                onNoteEnd(note)
            }
            if let next = jobs.first, bar.content == .resting { bar.show(.working(next.take.isCommand ? "Editing" : "Writing")) }
            keys.needsEscape = isWorking
        }
        jobs.append((take, job))
        if let note = take.note { written.append(note) }
        keys.needsEscape = true
    }

    /// Esc while the text is being written.
    private func cancelWork() {
        guard isWorking else { return }
        for job in jobs { job.task.cancel() }
        tools.play(.cancel)
        bar.rest()
    }

    /// `target` was in front when the user stopped speaking.
    private func dictate(_ take: Take, _ target: Target?) async {
        let samples = take.samples.withLock { $0 }
        // The sound of the start can be on the recording.
        guard Loudness.containsSpeech(Array(samples.dropFirst(SpeechEngine.sampleRate / 6))) else { return bar.rest() }
        let keepsSound = tools.soundDays() > 0
        async let kept: Void = keepsSound ? history.keep(samples, for: take.date) : ()
        do {
            let (dictation, result) = try await write(samples, date: take.date, target: target)
            await kept
            if Task.isCancelled { return await cancelled(take, target) }
            guard !dictation.raw.isEmpty else {
                // A cough is not worth a message, a sentence is.
                guard take.seconds > 3 else {
                    history.removeSound(take.date)
                    return bar.rest()
                }
                return await failed(take, target, "No words recognised")
            }
            history.add(dictation)
            // It may still be there from the first try.
            if !keepsSound, history.sounds.contains(take.date) { history.removeSound(take.date) }
            if let note = take.note { return add(result.passage, to: note) }
            await insert(result.passage, into: target)
            if result.pressesReturn, tools.front() == target {
                // The app has to take the text first.
                try? await Task.sleep(for: .milliseconds(120))
                tools.pressReturn()
                // The next text belongs to a new message.
                lastInsertion = nil
            }
        } catch is CancellationError {
            await kept
            await cancelled(take, target)
        } catch {
            Logger(subsystem: "Murmel", category: "dictation").error("\(error.localizedDescription)")
            await kept
            await failed(take, target, "Not written")
        }
    }

    private func failed(_ take: Take, _ target: Target?, _ reason: String) async {
        let samples = take.samples.withLock { $0 }
        if !take.isCommand {
            await history.keep(samples, for: take.date)
            history.add(Dictation(date: take.date, app: target?.name, bundle: target?.bundle, raw: "", text: "", seconds: take.seconds, state: .failed))
        }
        bar.tell(reason, actions: [.init(title: "Try Again") { [weak self] in self?.work(on: take, self?.target(of: take)) }], for: .seconds(8))
    }

    /// The same for a new dictation and for one that is written again.
    private func write(_ samples: [Float], date: Date, target: Target?) async throws -> (dictation: Dictation, result: Composer.Result) {
        let raw = try await tools.transcribe(samples).trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        let result = raw.isEmpty ? .init(passage: Passage("")) : await tools.composer().compose(raw, app: target?.bundle, clean: tools.clean, rewrite: tools.rewrite)
        let dictation = Dictation(
            date: date, app: target?.name, bundle: target?.bundle, raw: raw, text: result.passage.plain,
            seconds: Double(samples.count) / Double(SpeechEngine.sampleRate), edits: result.edits)
        return (dictation, result)
    }

    private func runCommand(_ take: Take, _ target: Target?) async {
        do {
            let spoken = try await tools.transcribe(take.samples.withLock { $0 }).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !spoken.isEmpty else { return bar.rest() }
            let selection = await tools.selection()
            let text = try await tools.command(spoken, selection)
            try Task.checkCancellation()
            history.add(Dictation(date: take.date, app: target?.name, bundle: target?.bundle, raw: spoken, text: text, seconds: take.seconds, isCommand: true))
            await insert(Passage(text), into: target, continues: false)
        } catch is CancellationError {
            await cancelled(take, target)
        } catch {
            await failed(take, target, error.localizedDescription)
        }
    }

    private func add(_ passage: Passage, to note: Note.ID) {
        lastPassage = passage
        if tools.addToNote(passage, note) { return bar.rest() }
        tools.copy(passage)
        bar.tell("The note is gone. Copied")
    }

    private func insert(_ passage: Passage, into target: Target?, continues: Bool = true) async {
        lastPassage = passage
        // Working on a long text takes a moment. If the user is somewhere else by then, the text must not land there.
        guard let target, tools.front() == target else {
            tools.copy(passage)
            return bar.tell("Copied. Press ⌘V")
        }
        var inserted = passage
        if continues, self.continues(in: target) {
            inserted.plain = " " + passage.plain
            inserted.html = passage.html.map { "&nbsp;" + $0 }
        }
        guard await tools.insert(inserted) else { return bar.tell("Copied. Press ⌘V") }
        bar.rest()
        lastInsertion = (target.pid, ProcessInfo.processInfo.systemUptime)
    }

    /// True when the cursor still stands right behind the previous dictation.
    private func continues(in target: Target) -> Bool {
        guard let lastInsertion, lastInsertion.app == target.pid else { return false }
        return keys.lastInput < lastInsertion.time && ProcessInfo.processInfo.systemUptime - lastInsertion.time < 120
    }}
