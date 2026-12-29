import AppKit
@testable import MurmelCore
import SwiftUI
import Testing
@testable import Murmel

private func day(_ days: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + days * 86_400) }
private func entry(_ date: Date, _ text: String = "Ja.", state: Dictation.State? = nil) -> Dictation {
    Dictation(date: date, app: "Mail", raw: text, text: state == nil ? text : "", seconds: 2, state: state)
}
private let sound = [Float](repeating: 0.1, count: 16_000)

@MainActor private func inLibrary(_ work: (URL) async throws -> Void) async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    try await work(library)
}

// MARK: History

@MainActor @Test func twoDictationsNeverShareAMoment() async throws {
    try await inLibrary { library in
        let history = History(library: library), now = day(0)
        history.add(entry(now))
        // None of them is in the list yet when the next one starts.
        let dates = (0..<4).map { _ in history.freeDate(now) }
        #expect(Set(dates + [now]).count == 5)
        #expect(history.freeDate(day(1)) == day(1))
    }
}

@MainActor @Test func theHistoryIsSortedAndSurvivesARestart() async throws {
    try await inLibrary { library in
        let history = History(library: library)
        for days in [2, 0, 1] as [Double] { history.add(entry(day(days), "Tag \(Int(days))")) }
        history.add(entry(day(1), "Tag 1, verbessert"))
        #expect(history.dictations.map(\.text) == ["Tag 2", "Tag 1, verbessert", "Tag 0"])
        let later = History(library: library)
        await later.load()
        #expect(later.dictations == history.dictations)
    }
}

@MainActor @Test func oldSoundsGoButTheOnlyCopyStaysLonger() async throws {
    try await inLibrary { library in
        let history = History(library: library)
        history.add(entry(day(0)))
        history.add(entry(day(0) + 5, state: .cancelled))
        history.add(entry(day(-20), state: .failed))
        for dictation in history.dictations { await history.keep(sound, for: dictation.date) }
        #expect(history.visible.count == 3)
        history.clean(keeping: 3, now: day(5))
        #expect(history.sounds == [day(0) + 5])
        // Without a text and without a sound there is nothing left to show.
        #expect(history.visible.map(\.date) == [day(0) + 5, day(0)])
    }
}

@MainActor @Test func aCorrectionTeachesNewWords() async throws {
    try await inLibrary { library in
        let model = AppModel(library: library, preferences: testPreferences())
        let old = entry(day(0), "Wir nutzen Gosti dafür.")
        model.history.add(old)
        #expect(model.correct(old, to: "Wir nutzen Ghostty dafür.") == [WordEntry(wrong: "Gosti", word: "Ghostty")])
        #expect(model.history[day(0)]?.text == "Wir nutzen Ghostty dafür." && model.history[day(0)]?.raw == "Wir nutzen Gosti dafür.")
        #expect(model.language.words == [WordEntry(wrong: "Gosti", word: "Ghostty")])
        // Known already, unchanged and empty.
        model.history.add(old)
        #expect(model.correct(old, to: "Wir nutzen Ghostty dafür.").isEmpty)
        let new = try #require(model.history[day(0)])
        #expect(model.correct(new, to: "  ").isEmpty && model.history[day(0)]?.text == "Wir nutzen Ghostty dafür.")
        // Switched off.
        model.preferences.learnsWords = false
        let other = entry(day(1), "Frag Webber bitte.")
        model.history.add(other)
        #expect(model.correct(other, to: "Frag Weberknecht bitte.").isEmpty && model.language.words.count == 1)
    }
}

@MainActor @Test func aDeletedDictationIsNotWrittenAgain() async throws {
    try await inLibrary { library in
        let history = History(library: library), old = entry(day(0), state: .failed)
        history.add(old)
        await history.keep(sound, for: old.date)
        history.write = { samples, old in
            #expect(samples.count == 16_000)
            history.delete(old)
            return entry(old.date, "Zu spät")
        }
        await history.retry(old)
        #expect(history.dictations.isEmpty && history.retrying.isEmpty && history.sounds.isEmpty)
    }
}

@MainActor @Test func everythingCanBeDeleted() async throws {
    try await inLibrary { library in
        let model = AppModel(library: library)
        let project = try #require(model.projects.create("A"))
        model.history.add(entry(day(0)))
        await model.history.keep(sound, for: day(0))
        model.projects.move([.dictation(day(0))], to: project)
        model.deleteDictations()
        #expect(model.entries.isEmpty && model.projects[project.id]?.items.isEmpty == true)
        let later = History(library: library)
        await later.load()
        #expect(later.dictations.isEmpty && later.sounds.isEmpty)
    }
}

/// The sound was saved, but Murmel ended before there was a text.
@MainActor @Test func aSoundWithoutAnEntryCanStillBeWritten() async throws {
    try await inLibrary { library in
        let first = History(library: library)
        first.add(entry(day(1)))
        for date in [day(0), day(1)] { await first.keep(sound, for: date) }
        let later = History(library: library)
        await later.load()
        #expect(later.visible.map(\.date) == [day(1), day(0)] && later.visible.map(\.state) == [nil, .failed])
        later.write = { _, old in entry(old.date, "Da ist es.") }
        await later.retry(later.dictations[1])
        #expect(later.dictations.map(\.text) == ["Ja.", "Da ist es."])
    }
}

@MainActor @Test func aShorterTimeSaysWhatItWouldDelete() async throws {
    try await inLibrary { library in
        let history = History(library: library)
        for days in [0, -1, -5] as [Double] { history.add(entry(day(days))) }
        for dictation in history.dictations { await history.keep(sound, for: dictation.date) }
        #expect(history.old(keeping: 14, now: day(0)).isEmpty && history.old(keeping: 3, now: day(0)) == [day(-5)] && history.old(keeping: 0, now: day(0) + 1).count == 3)
        #expect(history.sounds.count == 3)
    }
}

/// Without the list, nobody knows which recordings are the only copy.
@MainActor @Test func anUnreadableListDeletesNoRecording() async throws {
    try await inLibrary { library in
        let first = History(library: library)
        first.add(Dictation(date: day(-5), app: nil, raw: "", text: "", state: .failed))
        await first.keep(sound, for: day(-5))
        let list = library.appending(path: "dictations.jsonl"), good = try Data(contentsOf: list)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: list.path)
        let later = History(library: library)
        await later.load()
        #expect(later.problem != nil)
        later.clean(keeping: 0, now: day(0))
        #expect(later.sounds == [day(-5)] && FileManager.default.fileExists(atPath: later.file(day(-5)).path))
        // Readable again: the failed one has its two weeks.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: list.path)
        #expect(try Data(contentsOf: list) == good)
        await later.load()
        later.clean(keeping: 0, now: day(0))
        #expect(later.sounds == [day(-5)])
        later.clean(keeping: 0, now: day(10))
        #expect(later.sounds.isEmpty)
    }
}

// MARK: Language

/// The file was unreadable at the start and is back now, with everything in it.
@MainActor @Test func aListThatComesBackIsNotReplaced() async throws {
    try await inLibrary { library in
        let snippets = library.appending(path: "snippets.json"), questions = library.appending(path: "questions.json")
        try SnippetStore(folder: library).save([Snippet(trigger: "Grußformel", text: "Viele Grüße")])
        let before = Asker(library: library) { _, _, _ in Ask.Answer(points: []) }
        before.ask("Alt?", in: .everything, entries: [])
        await until { before.question == nil }
        for file in [snippets, questions] { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path) }
        let language = Language(library: library), asker = Asker(library: library) { _, _, _ in Ask.Answer(points: []) }
        #expect(language.snippets.isEmpty && language.problem != nil && asker.exchanges.isEmpty && asker.problem != nil)
        for file in [snippets, questions] { try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        language.save(Snippet(trigger: "Adresse", text: "Hauptstraße 1"))
        #expect(try SnippetStore(folder: library).all().map(\.trigger) == ["Grußformel", "Adresse"])
        asker.ask("Neu?", in: .everything, entries: [])
        await until { asker.question == nil }
        #expect(asker.exchanges.map(\.question) == ["Alt?", "Neu?"])
    }
}

/// Learned words are added without a click, so this must never cost the user the whole list.
@MainActor @Test func aDamagedListStaysAsItIs() async throws {
    try await inLibrary { library in
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let words = "Müller\nBörse\n".data(using: .isoLatin1)!, snippets = Data("[{\"trigger\"".utf8)
        try words.write(to: library.appending(path: "dictionary.txt"))
        try snippets.write(to: library.appending(path: "snippets.json"))
        let language = Language(library: library)
        #expect(language.problem?.contains("snippets.json") == true)
        language.problem = nil
        language.load()
        // Said once, and not at every visit.
        #expect(language.problem == nil)
        language.add([WordEntry(word: "Neu")])
        language.save(Snippet(trigger: "a", text: "b"))
        #expect(language.problem?.contains("snippets.json") == true && language.snippets.isEmpty)
        #expect(try Data(contentsOf: library.appending(path: "dictionary.txt")) == words)
        #expect(try Data(contentsOf: library.appending(path: "snippets.json")) == snippets)
    }
}

@MainActor @Test func theKeysOfANewTransformWorkAtOnce() async throws {
    try await inLibrary { library in
        let language = Language(library: library), own = Transform(name: "Reim", detail: "", prompt: "Make it rhyme."), combo = KeyCombo(code: 40, modifiers: [.control, .option], key: "K")
        try language.set(combo, for: .transform(own.id))
        var count = 0
        language.onShortcuts = { count += 1 }
        language.save(own)
        #expect(count == 1)
        // One that was never saved gives its keys back at the next start.
        try language.set(KeyCombo(code: 37, modifiers: [.control, .option], key: "L"), for: .transform(UUID()))
        #expect(Language(library: library).shortcuts.all.values.map(\.key).sorted() == (Shortcuts().all.values.map(\.key) + ["K"]).sorted())
    }
}

@MainActor @Test func whatTheUserSetsUpSurvivesARestart() async throws {
    try await inLibrary { library in
        let language = Language(library: library)
        language.add([WordEntry(word: "Murmel"), WordEntry(wrong: "Gosti", word: "Ghostty")])
        language.replace(WordEntry(word: "Murmel"), with: WordEntry(word: "Murmeln"))
        let snippet = Snippet(trigger: "Terminlink", text: "https://example.com")
        language.save(snippet)
        language.add([Snippet(trigger: "terminlink", text: "doppelt"), Snippet(trigger: "Adresse", text: "Berlin")])
        language.change { $0.cleanup = .medium }
        let own = Transform(name: "Reim", detail: "", prompt: "Make it rhyme.")
        language.save(own)
        try language.set(KeyCombo(code: 40, modifiers: [.control, .option], key: "K"), for: .transform(own.id))
        #expect(language.problem == nil)

        let later = Language(library: library)
        #expect(Set(later.words.map(\.word)) == ["Murmeln", "Ghostty"])
        #expect(later.snippets.map(\.text) == ["https://example.com", "Berlin"])
        #expect(later.style.cleanup == .medium && later.transforms == Transform.builtIn + [own])
        #expect(later.shortcuts[.transform(own.id)]?.key == "K")
        later.remove(own)
        #expect(later.shortcuts[.transform(own.id)] == nil && later.transforms == Transform.builtIn)
    }
}

@MainActor @Test func builtInTransformsCanBeBroughtBack() async throws {
    try await inLibrary { library in
        let language = Language(library: library)
        var polish = Transform.builtIn[0]
        polish.prompt = "Anders"
        let own = Transform(name: "Reim", detail: "", prompt: "Make it rhyme.")
        language.save(polish)
        language.save(own)
        language.remove(Transform.builtIn[1])
        language.resetTransforms()
        #expect(language.transforms == Transform.builtIn + [own])
    }
}

@MainActor @Test func keysAreRegisteredOnlyWhenTheyChanged() async throws {
    try await inLibrary { library in
        let language = Language(library: library)
        var count = 0
        language.onShortcuts = { count += 1 }
        language.load()
        #expect(count == 0)
        // Changed in another app.
        var other = Shortcuts()
        try other.set(nil, for: .note)
        try other.save(to: library)
        language.load()
        #expect(count == 1 && language.shortcuts[.note] == nil)
        language.resetShortcuts()
        #expect(count == 2 && language.shortcuts == Shortcuts())
    }
}

// MARK: Preferences

@MainActor @Test func settingsAreKept() throws {
    let name = "murmel-test-\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let first = Preferences(defaults) { _ in true }
    #expect(first.dictationKey == .function && first.soundDays == 14 && first.playsSounds && !first.mutesSound && first.autoTransform == nil)
    #expect(first.speechModel == .nano && first.meetingModel == .large)
    first.speechModel = .tiny
    first.meetingModel = .tiny
    first.dictationKey = .rightCommand
    first.soundDays = 0
    first.autoTransform = Transform.builtIn[0].id
    first.barEdge = .left
    first.closedBanners.insert("home")
    first.playsSounds = false
    let second = Preferences(defaults) { _ in true }
    #expect(second.dictationKey == .rightCommand && second.soundDays == 0 && second.autoTransform == Transform.builtIn[0].id && second.barEdge == .left)
    #expect(second.closedBanners == ["home"] && !second.playsSounds)
    #expect(second.speechModel == .tiny && second.meetingModel == .tiny)
    // A model that a later version no longer has.
    defaults.set("gone", forKey: "speechModel")
    #expect(Preferences(defaults) { _ in true }.speechModel == .nano)
    second.autoTransform = nil
    #expect(Preferences(defaults).autoTransform == nil)
}

@MainActor @Test func onlyModelsOnThisMacAreUsed() throws {
    let name = "murmel-test-\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let file = FileManager.default.temporaryDirectory.appending(path: "mine-\(UUID()).bin")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("lmgg".utf8).write(to: file)
    let mine = try #require(CustomModel(file))

    let preferences = Preferences(defaults) { $0 == .tiny || $0 == .custom(mine.id) }
    #expect(preferences.speechModel == .tiny && preferences.meetingModel == .tiny)
    preferences.speechModel = .custom(mine.id)
    preferences.meetingModel = .custom(mine.id)
    preferences.cleanupModel = mine.id
    preferences.writingModel = "gone.gguf"
    #expect(Preferences(defaults) { _ in true }.speechModel == .custom(mine.id))
    #expect(Preferences(defaults) { $0 == .nano }.speechModel == .nano)
    #expect(preferences.writingFile == TextEngine.summaryModel)
    #expect(Preferences(defaults).writingModel.isEmpty)
    preferences.forget(mine)
    #expect(preferences.speechModel == .tiny && preferences.meetingModel == .tiny && preferences.cleanupModel.isEmpty && preferences.writingModel == "gone.gguf")
}

// MARK: Notes

@MainActor private func editors(in view: some View) -> (count: Int, window: NSWindow) {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    window.contentView?.layoutSubtreeIfNeeded()
    return (noteEditors(in: window.contentView!), window)
}
@MainActor private func noteEditors(in view: NSView) -> Int { (view is NoteTextView ? 1 : 0) + view.subviews.map(noteEditors).reduce(0, +) }

@MainActor @Test func aNoteIsWrittenInOnePlaceOnly() async throws {
    try await inLibrary { library in
        let model = AppModel(library: library, preferences: testPreferences())
        model.newNote(with: "Einkauf")
        let note = try #require(model.notes.all.first)
        #expect(model.notes.inWindows == [note.id] && model.noteRequest == note.id)

        #expect(editors(in: NotesPage(model: model)).count == 0)
        let own = editors(in: NoteWindow(model: model, id: note.id))
        #expect(own.count == 1)
        // The window closes, and the page has the note back.
        own.window.contentView = nil
        await until { model.notes.inWindows.isEmpty }
        #expect(editors(in: NotesPage(model: model)).count == 1)
    }
}

@MainActor @Test func aNoteThatIsGoneIsNotWrittenAgain() async throws {
    try await inLibrary { library in
        let notes = Notes(library: library), note = try #require(notes.create(with: "Einkauf"))
        try FileManager.default.removeItem(at: note.file)
        notes.save(NSAttributedString(string: "Zu spät"), to: note)
        #expect(notes.all.isEmpty && notes.problem == nil)
    }
}

/// Settings that no other test and no real app shares.
@MainActor func testPreferences() -> Preferences { Preferences(UserDefaults(suiteName: "murmel-test-\(UUID())")!) }
