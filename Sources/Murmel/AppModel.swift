import AVFoundation
import AppKit
import MurmelCore
import SwiftUI
import os

/// Holds everything the windows, the bar and the menu work with.
@MainActor @Observable final class AppModel {
    enum Status: Equatable {
        case loading, ready
        case failed(String)
    }

    private(set) var status = Status.loading
    /// False until macOS lets Murmel notice the dictation key.
    private(set) var hearsKey = false
    /// False while macOS still opens its emoji window when fn is pressed.
    private(set) var ownsGlobe = false
    /// Shortcuts that another app has taken.
    private(set) var refused: [KeyCombo] = []

    /// Counts up to ask for the main window; only a SwiftUI view can open it.
    private(set) var windowRequests = 0
    /// The same for the window with the last change of a transform and for notes in their own window.
    private(set) var changesRequests = 0
    private(set) var noteRequest: Note.ID?
    /// False while a note is being spoken: the app in front stays in front.
    private(set) var noteTakesFocus = true

    var page: Page? = .home
    var search = ""
    var isSearching = false
    /// The open part of the settings; nil while they are closed.
    var settings: SettingsPage?
    /// The note on the page "Notes"; setting it leads there.
    var openedNote: Note.ID? {
        didSet { if openedNote != nil, page != .notes || !search.isEmpty || meetings.selection != nil { show(.notes) } }
    }
    /// A project that was just made and still has to get its name.
    var namesProject: Project.ID?

    /// The place in the conversation an answer comes from; the open meeting shows it.
    var target: Int? { didSet { if target != nil { jumps += 1 } } }
    /// Counts up, so that the same place can be shown a second time.
    private(set) var jumps = 0
    /// The shortcut whose new keys are being waited for. Only one field at a time can take them.
    var recordedShortcut: ShortcutAction?

    let library: URL
    let engines: Engines
    let history: History
    let language: Language
    let meetings: MeetingController
    let projects: Projects
    let notes: Notes
    let asker: Asker
    let bar: BarModel
    let dictation: DictationController
    let transformer: Transformer
    let preferences: Preferences
    let calendar: MeetingCalendar
    let screen = ScreenPicture()
    @ObservationIgnored private let shortcuts = HotkeyCenter()
    @ObservationIgnored private let globe = GlobeFilter()
    @ObservationIgnored private var calls: CallWatcher?

    init(library: URL = Folders.library, dictations: [Dictation] = [], preferences: Preferences = .shared, calendar: MeetingCalendar = .init(),
        microphone: (@MainActor (@escaping SampleHandler) throws -> () -> Void)? = nil
    ) {
        self.library = library
        self.calendar = calendar
        let engines = Engines(), bar = BarModel(), language = Language(library: library)
        let history = History(library: library, dictations: dictations)
        self.engines = engines
        self.bar = bar
        self.language = language
        self.history = history
        self.preferences = preferences
        meetings = MeetingController(engines: engines, library: library.appending(path: "Meetings", directoryHint: .isDirectory))
        projects = Projects(library: library)
        notes = Notes(library: library)
        asker = Asker(library: library, engines: engines)
        var tools = DictationController.Tools.real(engines: engines, language: language, preferences: preferences, meetings: meetings, notes: notes)
        if let microphone { tools.record = microphone }
        dictation = DictationController(history: history, bar: bar, tools: tools)
        transformer = Transformer(
            bar: bar,
            tools: .init(
                selection: TextInserter.selection, run: { try await Rewriter.run($0, on: $1, engine: engines.large()) }, front: DictationController.Target.front,
                insert: TextInserter.insert, copy: TextInserter.copy, undo: TextInserter.undo))
        meetings.onTrash = { [projects] in projects.move([.meeting($0.folder.lastPathComponent)], to: nil) }
        dictation.keys.chosen = { preferences.dictationKey }
        dictation.keys.isOwnShortcut = { code, flags in
            language.shortcuts.action(for: KeyCombo(code: code, modifiers: .init(NSEvent.ModifierFlags(rawValue: UInt(flags))), key: "")) != nil
        }
        language.onShortcuts = { [weak self] in self?.registerShortcuts() }
        dictation.onNoteEnd = { [weak self] in self?.tidy($0) }
        transformer.onShowChanges = { [weak self] in self?.changesRequests += 1 }
    }

    /// Everything in the library.
    var entries: [LibraryEntry] {
        meetings.entries.map(LibraryEntry.meeting) + history.visible.map(LibraryEntry.dictation) + notes.all.map(LibraryEntry.note)
    }

    /// Numbers about everything, worked out again only after something changed.
    var insights: Insights {
        let key: [AnyHashable] = [history.revision, meetings.revision, projects.revision, language.style.apps, Calendar.current.startOfDay(for: .now)]
        if let known, known.key == key { return known.insights }
        let style = language.style
        let insights = Insights(
            dictations: history.dictations,
            meetings: meetings.entries.compactMap { entry in
                entry.info.seconds.map { .init(start: entry.info.start, seconds: $0, people: entry.people, project: projects.project(of: .meeting(entry.meeting.folder.lastPathComponent))?.id) }
            }, group: style.group)
        known = (key, insights)
        return insights
    }
    @ObservationIgnored private var known: (key: [AnyHashable], insights: Insights)?

    // MARK: What the user does

    func show(_ page: Page) {
        search = ""
        isSearching = false
        meetings.selection = nil
        self.page = page
    }

    func createProject(with dropped: [Dropped] = []) {
        guard let project = projects.create() else { return }
        if !dropped.isEmpty { projects.drop(dropped, on: project) }
        namesProject = project.id
        show(.project(project.id))
    }

    /// Opens a new note in its own small window, wherever the user is.
    func newNote(with text: String = "") {
        if let note = notes.create(with: text) { openWindow(for: note) }
    }

    /// The same with the microphone on. A second time ends it, like every other way to speak.
    func speakNote() {
        if case .note = bar.purpose { return dictation.toggle() }
        guard !dictation.isRecording, let note = notes.create() else { return }
        dictation.speak(into: note.id)
        openWindow(for: note, takesFocus: !dictation.isRecording)
    }

    /// Called when a note is closed or was spoken: an empty one goes.
    func tidy(_ id: Note.ID) {
        guard !dictation.isBusy(with: id), !notes.inWindows.contains(id), notes.removeIfEmpty(id) else { return }
        projects.move([.note(id)], to: nil)
        if openedNote == id { openedNote = nil }
    }

    func openWindow(for note: Note, takesFocus: Bool = true) {
        noteTakesFocus = takesFocus
        // The page may show this note and have unsaved words.
        NotificationCenter.default.post(name: .saveNow, object: nil)
        notes.inWindows.insert(note.id)
        noteRequest = note.id
    }
    func noteWindowOpened() { noteRequest = nil }

    func toggleMeeting() {
        if meetings.recording != nil { return meetings.stop() }
        Task {
            await meetings.start()
            if meetings.recording != nil { requestWindow() }
        }
    }

    func requestWindow() { windowRequests += 1 }

    /// Shows the place an answer comes from.
    func open(_ source: Ask.Excerpt) {
        switch source.id {
        case .meeting(let name):
            guard let entry = meetings.entries.first(where: { $0.meeting.folder.lastPathComponent == name }) else { return }
            target = source.turn
            meetings.selection = entry.id
        case .dictation(let date):
            guard let dictation = history[date] else { return }
            meetings.selection = nil
            // The search shows exactly this one, wherever it is in a long list.
            isSearching = true
            search = String(dictation.text.prefix(60))
        case .note(let id): openedNote = id
        }
    }

    func deleteDictations() {
        projects.move(history.dictations.map { .dictation($0.date) }, to: nil)
        history.deleteAll()
    }

    func delete(_ dictation: Dictation) {
        history.delete(dictation)
        projects.move([.dictation(dictation.date)], to: nil)
    }

    func delete(_ note: Note) {
        notes.remove(note) { [projects] in projects.move([.note(note.id)], to: nil) }
    }

    /// Saves a corrected dictation and learns the new words in it. Returns what was learned, so that it can be taken back.
    func correct(_ dictation: Dictation, to text: String) -> [WordEntry] {
        let known = Set(language.words)
        let new = history.edit(dictation, to: text).filter { !known.contains($0) }
        guard preferences.learnsWords, !new.isEmpty else { return [] }
        language.add(new)
        return new
    }

    /// The files may have been changed elsewhere while Murmel was in the background.
    func reload() {
        projects.load()
        language.load()
        notes.load()
    }

    // MARK: Start

    func start() async {
        await history.load()
        history.clean(keeping: preferences.soundDays)
        await meetings.load()
        let calls = CallWatcher(meetings: meetings, calendar: calendar) { [weak self] in self?.requestWindow() }
        self.calls = calls
        Task { await calls.run() }
        registerShortcuts()
        Task {
            // Works without a restart as soon as the permission is there.
            while !dictation.keys.start() { try? await Task.sleep(for: .seconds(1)) }
            hearsKey = true
        }
        Task { [globe, preferences] in
            for await key in Observations({ preferences.dictationKey }) { globe.turn(on: key == .function) }
        }
        Task {
            while !Permission.insertion.isGranted { try? await Task.sleep(for: .seconds(1)) }
            ownsGlobe = globe.start()
        }
        // Now, and again whenever another model is chosen.
        for await (model, _) in Observations({ [preferences] in (preferences.speechModel, preferences.cleanupModel) }) { await load(model) }
    }

    private func load(_ model: SpeechEngine.Model) async {
        status = .loading
        let start = ContinuousClock.now
        do {
            try await engines.warmUp(model)
            status = .ready
            Logger(subsystem: "Murmel", category: "app").notice("\(model.name, privacy: .public) ready after \(ContinuousClock.now - start, privacy: .public)")
        } catch {
            status = .failed(error.localizedDescription)
            Logger(subsystem: "Murmel", category: "app").error("Not ready: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func registerShortcuts() {
        refused = shortcuts.register(language.shortcuts.all.compactMap { action, combo in
            if case .transform(let id) = action, language.transform(id) == nil { return nil }
            return (combo, { [weak self] in self?.perform(action, $0) })
        })
    }

    /// Off while the user presses the keys for a new shortcut, which would otherwise start something.
    func pauseShortcuts(_ isPaused: Bool) {
        if isPaused { shortcuts.register([]) } else { registerShortcuts() }
    }

    func perform(_ action: ShortcutAction, _ press: HotkeyCenter.Press = .down) {
        if action == .command { return dictation.command(press) }
        // Pasting waits until the keys are up: some apps look at the keyboard themselves and would see ⌃⌥⌘V.
        let pastes: Bool = switch action { case .pasteLast, .transform: true; default: false }
        guard press == (pastes ? .up : .down) else { return }
        switch action {
        case .handsFree: dictation.toggle()
        case .pasteLast: dictation.pasteLast()
        case .copyLast: dictation.copyLast()
        case .note: speakNote()
        case .meeting: toggleMeeting()
        case .changes: changesRequests += 1
        // The bar can show only one thing at a time, and a running dictation comes first.
        case .transform(let id): if let transform = language.transform(id), !dictation.isRecording { transformer.run(transform) }
        case .command: break
        }
    }
}

extension DictationController.Target {
    @MainActor static func front() -> Self? {
        NSWorkspace.shared.frontmostApplication.map { .init(pid: $0.processIdentifier, name: $0.localizedName, bundle: $0.bundleIdentifier) }
    }
}

extension DictationController.Tools {
    struct NoMicrophone: LocalizedError { var errorDescription: String? { "Murmel may not use the microphone yet" } }

    @MainActor static func real(engines: Engines, language: Language, preferences: Preferences, meetings: MeetingController, notes: Notes) -> Self {
        .init(
            transcribe: { try await engines.speech(preferences.speechModel).transcribe($0) },
            clean: { text, words in
                guard let engine = try? await engines.cleanup() else { return text }
                return await Cleanup.run(text, words: words, on: engine)
            },
            rewrite: { try await Rewriter.run($1, on: $0, engine: engines.large()) },
            command: { try await Rewriter.command($0, selection: $1, engine: engines.large()) },
            prepare: { _ = try? await engines.large() },
            composer: {
                var composer = Composer(words: language.words, snippets: language.snippets, style: language.style)
                composer.always = language.transform(preferences.autoTransform)?.prompt
                return composer
            },
            record: { handler in
                guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw NoMicrophone() }
                let microphone = Microphone(device: preferences.microphone.isEmpty ? nil : preferences.microphone, handler)
                try microphone.start()
                return { microphone.stop() }
            },
            front: DictationController.Target.front, selection: TextInserter.selection, insert: TextInserter.insert,
            addToNote: { notes.add($0.plain, to: $1) }, pressReturn: TextInserter.pressReturn, copy: TextInserter.copy,
            // Not on the recording of a meeting.
            play: { if preferences.playsSounds, meetings.recording == nil { ChimePlayer.play($0) } },
            mute: {
                // In a call the others must stay audible.
                guard preferences.mutesSound, meetings.recording == nil, meetings.callApp == nil else { return nil }
                let hush = Hush(after: preferences.playsSounds ? .milliseconds(350) : .zero)
                return { hush.end() }
            },
            soundDays: { preferences.soundDays })
    }
}

/// Turns the sound of the Mac off, but only after the start of the dictation was heard.
@MainActor private final class Hush {
    private var device: AudioObjectID?
    private var start: Task<Void, Never>?

    init(after delay: Duration) {
        start = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { device = Loudspeaker.mute() }
        }
    }

    func end() {
        start?.cancel()
        if let device { Loudspeaker.unmute(device) }
        device = nil
    }
}

@MainActor enum ChimePlayer {
    private static var players: [Chime: AVAudioPlayer] = [:]

    static func play(_ chime: Chime) {
        if players[chime] == nil { players[chime] = try? AVAudioPlayer(data: chime.wave) }
        players[chime]?.currentTime = 0
        players[chime]?.play()
    }
}
