import AppKit
import AVFoundation
import MurmelCore
import Synchronization
import os

/// Records meetings, works on them afterwards and knows all of them.
@MainActor @Observable final class MeetingController {
    struct Entry: Identifiable, Sendable {
        let meeting: Meeting
        let info: MeetingInfo
        let searchText: String
        /// The first lines of the summary.
        let overview: String?
        /// The others: the names the user confirmed, otherwise who was invited.
        let people: [String]
        var id: URL { meeting.folder }

        nonisolated static func load(_ meeting: Meeting) -> Entry? {
            guard let info = meeting.info else { return nil }
            let names = (meeting.transcript?.speakers ?? []).filter { $0.id != 0 }.compactMap(\.name)
            return Entry(meeting: meeting, info: info, searchText: meeting.searchText, overview: meeting.summary?.overview, people: names.isEmpty ? info.attendees : names)
        }
    }

    struct Recording {
        let meeting: Meeting
        let start: Date
        var turns: [Turn] = []
        /// The app that is in the call, when the recording belongs to one.
        var app: String?
        /// False until the Mac has played any sound. Then the permission may be missing.
        var hearsOthers = false
        var cannotSave = false
        /// Sources that are not recorded at the moment.
        var losses: Set<String> = []
        var pauses: [MeetingInfo.Pause] = []
        var pausedAt: Date?
        var isPaused: Bool { pausedAt != nil }

        /// How much is recorded, without the pauses.
        func seconds(at now: Date = .now) -> TimeInterval {
            max(0, (pausedAt ?? now).timeIntervalSince(start) - pauses.reduce(0) { $0 + $1.seconds })
        }

        /// Ends the pause and returns how long it was.
        mutating func resume(at now: Date = .now) -> TimeInterval {
            guard let pausedAt else { return 0 }
            let pause = MeetingInfo.Pause(at: seconds(at: now), seconds: max(0, now.timeIntervalSince(pausedAt)))
            pauses.append(pause)
            self.pausedAt = nil
            return pause.seconds
        }
    }

    private(set) var entries: [Entry] = [] { didSet { revision += 1 } }
    /// Counts the changes of `entries`.
    private(set) var revision = 0
    var recording: Recording?
    private(set) var working: [URL: MeetingProcessor.Step] = [:]
    /// Names of the files that are being read.
    private(set) var importing: [String] = []
    /// Shown once as an alert.
    var problem: String?
    /// Something went wrong that the meeting's own file could not record either.
    private(set) var problems: [URL: String] = [:]
    /// Counts up whenever the files of a meeting changed.
    private(set) var changes: [URL: Int] = [:]
    var selection: URL?
    /// The app that is in a call right now, whether it is recorded or not.
    var callApp: String?
    /// Called when a part of a running recording is lost, because the window is usually hidden behind the call.
    @ObservationIgnored var onLoss: (String) -> Void = { _ in }
    @ObservationIgnored var onTrash: (Meeting) -> Void = { _ in }

    @ObservationIgnored private let engines: Engines
    @ObservationIgnored private let library: URL
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var systemAudio: SystemAudio?
    @ObservationIgnored private var tracks: [(writer: TrackWriter, captions: LiveCaptions, stream: AsyncStream<Piece>.Continuation, task: Task<Void, Never>)] = []
    /// One meeting after the other, because the models need most of the memory.
    @ObservationIgnored private var lastJob: Task<Void, Never>?
    /// The language of a new summary that was asked for and has not been written yet.
    @ObservationIgnored private var unwritten: [URL: String?] = [:]

    private typealias Piece = (samples: [Float], offset: TimeInterval)
    private let log = Logger(subsystem: "Murmel", category: "meeting")

    init(engines: Engines, library: URL = Meeting.library) {
        self.engines = engines
        self.library = library
    }

    // MARK: Library

    func load() async {
        entries = await Task.detached { [library, running = recording?.meeting] in
            Meeting.all(in: library).compactMap { meeting in
                if meeting != running { try? meeting.addMissingEnd() }
                return Entry.load(meeting)
            }
        }.value
        // After a crash: whatever is missing is made now. What failed before waits for the user.
        for entry in entries where entry.meeting.isUnfinished && entry.info.failure == nil && entry.meeting != recording?.meeting {
            finishWork(on: entry.meeting)
        }
    }

    func changed(_ meeting: Meeting) {
        changes[meeting.folder, default: 0] += 1
        let count = changes[meeting.folder]
        Task {
            let entry = await Task.detached { Entry.load(meeting) }.value
            // Another change came in between, and what was read here may be out of date.
            guard changes[meeting.folder] == count else { return }
            entries.removeAll { $0.id == meeting.folder }
            if let entry { entries.append(entry) }
            entries.sort { $0.info.start > $1.info.start }
        }
    }

    /// Changes the meeting's own file and shows the result.
    private func update(_ meeting: Meeting, _ change: (inout MeetingInfo) -> Void) {
        do { try meeting.update(change) } catch {
            problems[meeting.folder] = error.localizedDescription
            log.error("Meeting file: \(error.localizedDescription)")
        }
        changed(meeting)
    }

    func moveToTrash(_ meeting: Meeting) {
        guard recording?.meeting != meeting, working[meeting.folder] == nil else { return }
        NSWorkspace.shared.recycle([meeting.folder]) { _, error in
            Task { @MainActor in
                if let error { self.problems[meeting.folder] = error.localizedDescription }
                if self.selection == meeting.folder, error == nil { self.selection = nil }
                if error == nil { self.onTrash(meeting) }
                self.changed(meeting)
            }
        }
    }

    // MARK: Recording

    /// `app` is the bundle identifier of the app in the call.
    func start(app: String? = nil) async {
        guard recording == nil else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            problem = "Murmel may not use the microphone yet. Allow it under Settings, Permissions."
            return
        }
        let app = app ?? callApp
        let event = await MeetingCalendar.currentEvent()
        guard recording == nil else { return }
        var created: Meeting?
        do {
            let info = MeetingInfo(
                title: event?.title ?? "", start: .now, app: app.map(AppNames.name), attendees: event?.attendees ?? [])
            let meeting = try Meeting.create(info, in: library)
            created = meeting
            let clock = AVAudioTime.seconds(forHostTime: mach_absolute_time())
            let me = try openTrack(.me, of: meeting, clock: clock), others = try openTrack(.others, of: meeting, clock: clock)
            let chosen = Preferences.shared.microphone
            let microphone = Microphone(device: chosen.isEmpty ? nil : chosen, onProblem: { [weak self] in self?.report($0, "microphone") }, me)
            let systemAudio = SystemAudio(onProblem: { [weak self] in self?.report($0, "sound of the Mac") }, others)
            try microphone.start()
            self.microphone = microphone
            recording = Recording(meeting: meeting, start: info.start, app: app)
            selection = meeting.folder
            changed(meeting)
            do {
                try systemAudio.start()
                self.systemAudio = systemAudio
            } catch {
                // The own side is worth recording even if the other one fails.
                report(error.localizedDescription, "sound of the Mac")
            }
        } catch {
            closeTracks()
            tracks = []
            // Nothing was recorded yet, so the new folder is empty.
            if let created { try? FileManager.default.removeItem(at: created.folder) }
            problem = error.localizedDescription
        }
    }

    /// Nothing is recorded during a pause, and it does not count.
    func togglePause() {
        guard let recording else { return }
        if recording.isPaused {
            let seconds = self.recording!.resume()
            for track in tracks { track.writer.skip(seconds) }
            do { try microphone?.start() } catch { report(error.localizedDescription, "microphone") }
            do { try systemAudio?.start() } catch { report(error.localizedDescription, "sound of the Mac") }
        } else {
            self.recording!.pausedAt = .now
            microphone?.stop()
            systemAudio?.stop()
        }
        let pauses = self.recording!.pauses
        update(recording.meeting) { $0.pauses = pauses.isEmpty ? nil : pauses }
    }

    private func openTrack(_ track: Meeting.Track, of meeting: Meeting, clock: TimeInterval) throws -> SampleHandler {
        let writer = try TrackWriter(meeting.recording(track), start: clock)
        let engines = engines
        let captions = LiveCaptions(
            speaker: track == .me ? 0 : 1, transcribe: { try await engines.speech(Preferences.shared.speechModel).transcribe($0, source: "captions, \(track)") },
            onTurn: { [weak self] in await self?.heard($0) })
        let (stream, continuation) = AsyncStream<Piece>.makeStream()
        let task = Task.detached {
            for await piece in stream { await captions.add(piece.samples, at: piece.offset) }
            await captions.finish()
        }
        tracks.append((writer, captions, continuation, task))
        let wasHeard = Mutex(track == .me)
        return { [weak self] samples, time in
            do {
                continuation.yield((samples, try writer.append(samples, at: time)))
            } catch {
                Task { @MainActor in self?.writingFailed(error) }
            }
            let isFirst = wasHeard.withLock { wasHeard in
                if wasHeard || !samples.contains(where: { $0 != 0 }) { return false }
                wasHeard = true
                return true
            }
            if isFirst { Task { @MainActor in self?.recording?.hearsOthers = true } }
        }
    }

    private func heard(_ turn: Turn) {
        guard let recording else { return }
        let turn = Turn(id: recording.turns.count + 1, speaker: turn.speaker, start: turn.start, end: turn.end, text: turn.text)
        do { try recording.meeting.add(live: turn) } catch { log.error("Live turn: \(error.localizedDescription)") }
        self.recording?.turns.append(turn)
        self.recording?.turns.sort { $0.start < $1.start }
    }

    private func writingFailed(_ error: any Error) {
        guard recording?.cannotSave == false else { return }
        recording?.cannotSave = true
        warn("The recording could not be saved from \(recordingClock) on: \(error.localizedDescription)")
    }

    /// `problem` is nil when the source works again.
    private func report(_ problem: String?, _ source: String) {
        guard recording != nil else { return }
        if let problem {
            warn("The \(source) was not recorded from \(recordingClock) on. \(problem)")
        } else if recording?.losses.contains(source) == true {
            update(recording!.meeting) { $0.warning = ($0.warning.map { $0 + "\n" } ?? "") + "The \(source) was recorded again from \(self.recordingClock) on." }
        }
        if problem == nil { recording?.losses.remove(source) } else { recording?.losses.insert(source) }
    }

    /// Stays with the meeting, so that a gap can be explained later.
    private func warn(_ text: String) {
        guard let meeting = recording?.meeting else { return }
        log.error("Recording: \(text)")
        update(meeting) { $0.warning = ($0.warning.map { $0 + "\n" } ?? "") + text }
        onLoss(text)
    }

    private var recordingClock: String {
        Duration.seconds(recording?.seconds() ?? 0).formatted(.time(pattern: .hourMinuteSecond))
    }

    private func closeTracks() {
        microphone?.stop()
        systemAudio?.stop()
        microphone = nil
        systemAudio = nil
        for track in tracks {
            track.stream.finish()
            try? track.writer.close()
        }
    }

    func stop() {
        guard var recording else { return }
        _ = recording.resume()
        closeTracks()
        // The last captions are not needed any more; the final transcript replaces them.
        for track in tracks { track.task.cancel() }
        tracks = []
        self.recording = nil
        update(recording.meeting) {
            $0.end = .now
            $0.pauses = recording.pauses.isEmpty ? nil : recording.pauses
            if !recording.hearsOthers, recording.app != nil {
                $0.warning = ($0.warning.map { $0 + "\n" } ?? "")
                    + "Nothing was heard from the others. Allow Murmel under Screen & System Audio Recording in the System Settings."
            }
        }
        finishWork(on: recording.meeting)
    }

    /// Closes the files when the app quits. The rest happens at the next start.
    func stopForQuitting() {
        guard var recording else { return }
        _ = recording.resume()
        closeTracks()
        try? recording.meeting.update {
            $0.end = .now
            $0.pauses = recording.pauses.isEmpty ? nil : recording.pauses
        }
    }

    // MARK: Files from elsewhere

    /// Makes a meeting from every sound or video file.
    func add(sounds: [URL]) {
        for file in sounds {
            let isScoped = file.startAccessingSecurityScopedResource(), name = file.lastPathComponent
            importing.append(name)
            Task {
                defer {
                    if isScoped { file.stopAccessingSecurityScopedResource() }
                    if let index = importing.firstIndex(of: name) { importing.remove(at: index) }
                }
                do {
                    let meeting = try await Task.detached { [library] in try await Meeting.importSound(file, in: library) }.value
                    changed(meeting)
                    finishWork(on: meeting)
                } catch { problem = error.localizedDescription }
            }
        }
    }

    func add(pictures: [Dropped], to meeting: Meeting) {
        let time = recording?.meeting == meeting ? recording?.seconds() : nil
        perform(on: meeting) {
            for picture in pictures {
                switch picture {
                case .file(let file):
                    let isScoped = file.startAccessingSecurityScopedResource()
                    defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
                    try meeting.add(picture: file)
                case .picture(let data, let type): try meeting.add(picture: data, ending: type.preferredFilenameExtension ?? "png", at: time ?? 0)
                case .entry: break
                }
            }
        }
    }

    func remove(_ picture: Meeting.Picture, from meeting: Meeting) {
        NSWorkspace.shared.recycle([picture.file]) { _, error in
            Task { @MainActor in
                if let error { self.problem = error.localizedDescription }
                self.changed(meeting)
            }
        }
    }

    // MARK: Corrections

    func edit(_ turn: Turn, in meeting: Meeting, to text: String?) { perform(on: meeting) { try meeting.edit(turn: turn.id, text: text) } }
    func restoreTranscript(of meeting: Meeting) { perform(on: meeting) { try meeting.restoreTranscript() } }

    /// Every change is a new version, so nothing is ever lost.
    func save(_ summary: Summary, in meeting: Meeting) {
        guard summary != meeting.summary else { return }
        perform(on: meeting) { try meeting.add(summary, transcript: meeting.transcript ?? .empty) }
    }

    private func perform(on meeting: Meeting, _ work: () throws -> Void) {
        do { try work() } catch {
            problem = error.localizedDescription
            log.error("Change: \(error.localizedDescription)")
        }
        changed(meeting)
    }

    // MARK: Work after the meeting

    /// Does what is still missing: transcript, sound file, summary.
    func finishWork(on meeting: Meeting) {
        work(on: meeting) { progress in
            if meeting.transcript == nil {
                let model = await Preferences.shared.meetingModel
                try await MeetingProcessor.transcribe(
                    meeting, owner: Self.owner, speech: { [engines = self.engines] in try await engines.speech(forMeeting: model) }, progress: progress)
                await self.changed(meeting)
            }
            let keep = await Preferences.shared.keepsSound
            let language = await Preferences.shared.summaryLanguage
            try MeetingProcessor.storeSound(meeting, keep: keep, progress: progress)
            if meeting.summary == nil {
                try await MeetingProcessor.summarize(
                    meeting, language: language.isEmpty ? nil : language, model: Preferences.shared.writingFile, progress: progress)
            }
        }
    }

    /// Writes another version, for example after the notes or names changed. The earlier ones stay. Without a `language`,
    /// the summary has the one that was spoken.
    func summarizeAgain(_ meeting: Meeting, language: String? = nil) {
        unwritten[meeting.folder] = .some(language)
        work(on: meeting) { progress in
            try await MeetingProcessor.summarize(meeting, language: language, model: Preferences.shared.writingFile, progress: progress)
            await MainActor.run { _ = self.unwritten.removeValue(forKey: meeting.folder) }
        }
    }

    /// After a failure: the same once more.
    func tryAgain(_ meeting: Meeting) {
        if let language = unwritten[meeting.folder] { summarizeAgain(meeting, language: language) } else { finishWork(on: meeting) }
    }

    private func work(
        on meeting: Meeting, _ job: @escaping @Sendable (@escaping MeetingProcessor.Progress) async throws -> Void
    ) {
        guard working[meeting.folder] == nil else { return }
        working[meeting.folder] = .voices
        problems[meeting.folder] = nil
        update(meeting) { $0.failure = nil }
        let previous = lastJob
        lastJob = Task {
            await previous?.value
            do {
                try await Task.detached {
                    try await job { step in Task { @MainActor in self.advance(meeting, to: step) } }
                }.value
            } catch {
                // The message can contain the title of the meeting, so the system log keeps it private.
                log.error("Meeting: \(error.localizedDescription)")
                update(meeting) { $0.failure = error.localizedDescription }
            }
            working[meeting.folder] = nil
            changed(meeting)
        }
    }

    private func advance(_ meeting: Meeting, to step: MeetingProcessor.Step) {
        if working[meeting.folder] != nil { working[meeting.folder] = step }
    }

    func rename(_ speaker: Int, in meeting: Meeting, to name: String) {
        do { try meeting.rename(speaker, to: name) } catch { problems[meeting.folder] = error.localizedDescription }
        changed(meeting)
    }

    /// The first name of the user account.
    nonisolated static var owner: String { NSFullUserName().split(separator: " ").first.map(String.init) ?? "Me" }
}

enum AppNames {
    /// Some calls run in a helper of the system.
    private static let helpers = ["com.apple.WebKit": "Safari", "com.apple.avconferenced": "FaceTime"]

    static func name(_ bundleID: String) -> String {
        if let name = helpers[bundleID] { return name }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return "A call" }
        return FileManager.default.displayName(atPath: url.path).replacing(".app", with: "")
    }
}
