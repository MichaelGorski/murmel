import AppKit
import MurmelCore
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
        let model = AppModel(library: library, preferences: Preferences(UserDefaults(suiteName: "murmel-test-\(UUID())")!))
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

// MARK: Language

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
    let first = Preferences(defaults)
    #expect(first.dictationKey == .rightOption && first.soundDays == 14 && first.playsSounds && !first.mutesSound && first.autoTransform == nil)
    first.dictationKey = .function
    first.soundDays = 0
    first.autoTransform = Transform.builtIn[0].id
    first.barEdge = .left
    first.closedBanners.insert("home")
    first.playsSounds = false
    let second = Preferences(defaults)
    #expect(second.dictationKey == .function && second.soundDays == 0 && second.autoTransform == Transform.builtIn[0].id && second.barEdge == .left)
    #expect(second.closedBanners == ["home"] && !second.playsSounds)
    second.autoTransform = nil
    #expect(Preferences(defaults).autoTransform == nil)
}

// MARK: Notes

@MainActor @Test func aNoteThatIsGoneIsNotWrittenAgain() async throws {
    try await inLibrary { library in
        let notes = Notes(library: library), note = try #require(notes.create(with: "Einkauf"))
        try FileManager.default.removeItem(at: note.file)
        notes.save(NSAttributedString(string: "Zu spät"), to: note)
        #expect(notes.all.isEmpty && notes.problem == nil)
    }
}
