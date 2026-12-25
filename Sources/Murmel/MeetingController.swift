import AppKit
import AVFoundation
import MurmelCore
import os

/// Records meetings, works on them afterwards and knows all of them.
@MainActor @Observable final class MeetingController {
    struct Entry: Identifiable, Sendable {
        let meeting: Meeting
        let info: MeetingInfo
        let searchText: String
        var id: URL { meeting.folder }

        nonisolated static func load(_ meeting: Meeting) -> Entry? {
            meeting.info.map { Entry(meeting: meeting, info: $0, searchText: meeting.searchText) }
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
    }

    private(set) var entries: [Entry] = []
    var recording: Recording?
    private(set) var working: [URL: MeetingProcessor.Step] = [:]
    private(set) var problems: [URL: String] = [:]
    /// Counts up whenever the files of a meeting changed.
    private(set) var changes: [URL: Int] = [:]
    var selection: URL?

    @ObservationIgnored private let engines: Engines
    @ObservationIgnored private let library: URL
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var systemAudio: SystemAudio?
    @ObservationIgnored private var tracks: [(writer: TrackWriter, captions: LiveCaptions, stream: AsyncStream<Piece>.Continuation, task: Task<Void, Never>)] = []
    /// One meeting after the other, because the models need most of the memory.
    @ObservationIgnored private var lastJob: Task<Void, Never>?

    private typealias Piece = (samples: [Float], offset: TimeInterval)
    private let log = Logger(subsystem: "Murmel", category: "meeting")

    init(engines: Engines, library: URL = Meeting.library) {
        self.engines = engines
        self.library = library
    }

    // MARK: Library

    func load() async {
        entries = await Task.detached { [library] in Meeting.all(in: library).compactMap(Entry.load) }.value
        // After a crash or an error: whatever is missing is made now.
        for entry in entries where entry.meeting.isUnfinished { finishWork(on: entry.meeting) }
    }

    func changed(_ meeting: Meeting) {
        changes[meeting.folder, default: 0] += 1
        Task {
            let entry = await Task.detached { Entry.load(meeting) }.value
            entries.removeAll { $0.id == meeting.folder }
            if let entry { entries.append(entry) }
            entries.sort { $0.info.start > $1.info.start }
        }
    }

    func moveToTrash(_ meeting: Meeting) {
        guard recording?.meeting != meeting, working[meeting.folder] == nil else { return }
        NSWorkspace.shared.recycle([meeting.folder]) { _, error in
            Task { @MainActor in
                if let error { self.problems[meeting.folder] = error.localizedDescription }
                if self.selection == meeting.folder, error == nil { self.selection = nil }
                self.changed(meeting)
            }
        }
    }

    // MARK: Recording

    /// `app` is the bundle identifier of the app in the call.
    func start(app: String? = nil) async {
        guard recording == nil else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            return show(error: "Murmel may not use the microphone yet. Open “Permissions” in the menu.")
        }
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
            let microphone = Microphone(me), systemAudio = SystemAudio(others)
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
                problems[meeting.folder] = error.localizedDescription
            }
        } catch {
            closeTracks()
            tracks = []
            // Nothing was recorded yet, so the new folder is empty.
            if let created { try? FileManager.default.removeItem(at: created.folder) }
            show(error: error.localizedDescription)
        }
    }

    private func openTrack(_ track: Meeting.Track, of meeting: Meeting, clock: TimeInterval) throws -> SampleHandler {
        let writer = try TrackWriter(meeting.recording(track), start: clock)
        let engines = engines
        let captions = LiveCaptions(
            speaker: track == .me ? 0 : 1, transcribe: { try await engines.speech().transcribe($0) },
            onTurn: { [weak self] in await self?.heard($0) })
        let (stream, continuation) = AsyncStream<Piece>.makeStream()
        let task = Task.detached {
            for await piece in stream { await captions.add(piece.samples, at: piece.offset) }
            await captions.finish()
        }
        tracks.append((writer, captions, continuation, task))
        return { [weak self] samples, time in
            do {
                continuation.yield((samples, try writer.append(samples, at: time)))
            } catch {
                Task { @MainActor in self?.writingFailed(error) }
            }
            if track == .others, samples.contains(where: { $0 != 0 }) {
                Task { @MainActor in
                    if self?.recording?.hearsOthers == false { self?.recording?.hearsOthers = true }
                }
            }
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
        guard let meeting = recording?.meeting, problems[meeting.folder] == nil else { return }
        problems[meeting.folder] = "The recording cannot be saved: \(error.localizedDescription)"
        log.error("Recording: \(error.localizedDescription)")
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

    func stop() async {
        guard let meeting = recording?.meeting else { return }
        closeTracks()
        for track in tracks { await track.task.value }
        tracks = []
        recording = nil
        if var info = meeting.info {
            info.end = .now
            try? meeting.save(info)
        }
        changed(meeting)
        finishWork(on: meeting)
    }

    /// Closes the files when the app quits. The rest happens at the next start.
    func stopForQuitting() {
        guard let meeting = recording?.meeting else { return }
        closeTracks()
        if var info = meeting.info {
            info.end = .now
            try? meeting.save(info)
        }
    }

    // MARK: Work after the meeting

    /// Does what is still missing: transcript, sound file, summary.
    func finishWork(on meeting: Meeting) {
        problems[meeting.folder] = nil
        work(on: meeting) { progress in
            if meeting.transcript == nil {
                try await MeetingProcessor.transcribe(meeting, owner: Self.owner, progress: progress)
                await self.changed(meeting)
            }
            let keep = await Preferences.keepsSound
            try MeetingProcessor.storeSound(meeting, keep: keep, progress: progress)
            if meeting.summary == nil { try await MeetingProcessor.summarize(meeting, progress: progress) }
        }
    }

    /// Writes another version, for example after the notes or names changed. The earlier ones stay.
    func summarizeAgain(_ meeting: Meeting) {
        work(on: meeting) { try await MeetingProcessor.summarize(meeting, progress: $0) }
    }

    private func work(
        on meeting: Meeting, _ job: @escaping @Sendable (@escaping MeetingProcessor.Progress) async throws -> Void
    ) {
        guard working[meeting.folder] == nil else { return }
        working[meeting.folder] = .voices
        let previous = lastJob
        lastJob = Task {
            await previous?.value
            do {
                try await Task.detached {
                    try await job { step in Task { @MainActor in self.advance(meeting, to: step) } }
                }.value
            } catch {
                problems[meeting.folder] = error.localizedDescription
                log.error("Meeting: \(error.localizedDescription, privacy: .public)")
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

    private func show(error: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "The meeting cannot be recorded"
        alert.informativeText = error
        alert.runModal()
    }
}

@MainActor enum Preferences {
    static var keepsSound: Bool {
        get { UserDefaults.standard.object(forKey: "keepsSound") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepsSound") }
    }
    static var offersNotes: Bool {
        get { UserDefaults.standard.object(forKey: "offersNotes") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "offersNotes") }
    }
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
