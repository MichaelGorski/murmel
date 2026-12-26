import Foundation
import Testing
@testable import Murmel
@testable import MurmelCore

private let mail = DictationController.Target(pid: 1, name: "Mail", bundle: "com.apple.mail")

// MARK: Transforms

@MainActor private final class Writer {
    struct Broken: LocalizedError { var errorDescription: String? { "The text is too long" } }

    let bar = BarModel()
    private(set) var transformer: Transformer!
    var front: DictationController.Target? = mail
    var selection: String? = "hey thomas"
    var isBroken = false, isSlow = false
    var result = "Hallo Thomas"
    private(set) var inserted: [String] = [], copied: [String] = [], undos = 0

    init() {
        transformer = Transformer(
            bar: bar,
            tools: .init(
                selection: { [unowned self] in selection },
                run: { [unowned self] _, text in try await run(text) },
                front: { [unowned self] in front },
                insert: { [unowned self] in
                    inserted.append($0.plain)
                    return true
                },
                copy: { [unowned self] in copied.append($0.plain) },
                undo: { [unowned self] in undos += 1 }))
    }

    private func run(_ text: String) async throws -> String {
        while isSlow { try await Task.sleep(for: .milliseconds(2)) }
        if isBroken { throw Broken() }
        return result.isEmpty ? text : result
    }

    func transform() async {
        transformer.run(Transform.builtIn[0])
        await until { !self.transformer.isWorking }
    }
}

@MainActor @Test func aTransformReplacesTheSelection() async throws {
    let page = Writer()
    var shown = 0
    page.transformer.onShowChanges = { shown += 1 }
    await page.transform()
    #expect(page.inserted == ["Hallo Thomas"] && page.bar.content == .message("Polish done"))
    #expect(page.transformer.change == .init(before: "hey thomas", after: "Hallo Thomas", transform: Transform.builtIn[0]))
    let actions = page.bar.actions
    #expect(actions.map(\.title) == ["Changes", "Undo"])
    actions[0].run()
    actions[1].run()
    #expect(shown == 1 && page.undos == 1)
    // In another app, ⌘Z would take back something else.
    page.front = nil
    actions[1].run()
    #expect(page.undos == 1 && page.bar.content == .message("Go back to Mail and press ⌘Z"))
}

@MainActor @Test func aTransformSaysWhatIsMissing() async {
    let page = Writer()
    page.selection = nil
    await page.transform()
    #expect(page.bar.content == .message("Select some text first"))
    page.selection = "Fertig."
    page.result = ""
    await page.transform()
    #expect(page.bar.content == .message("Nothing to change") && page.inserted.isEmpty)
    page.isBroken = true
    await page.transform()
    #expect(page.bar.content == .message("The text is too long") && page.transformer.change == nil)
}

@MainActor @Test func aTransformNeverLandsInAnotherApp() async {
    let page = Writer()
    page.isSlow = true
    page.transformer.run(Transform.builtIn[0])
    await until { page.bar.content == .working("Polish") }
    page.front = nil
    page.isSlow = false
    await until { !page.transformer.isWorking }
    #expect(page.inserted.isEmpty && page.copied == ["Hallo Thomas"] && page.bar.content == .message("Copied. Press ⌘V"))
}

@MainActor @Test func aTransformCanBeStopped() async {
    let page = Writer()
    page.isSlow = true
    page.transformer.run(Transform.builtIn[0])
    // A second press while it works does nothing.
    page.transformer.run(Transform.builtIn[1])
    await until { page.bar.content == .working("Polish") }
    page.transformer.cancel()
    await until { !page.transformer.isWorking }
    #expect(page.bar.content == .resting && page.inserted.isEmpty)
}

@MainActor @Test func theLastTextCanBeWrittenAgainOrFurther() async {
    let page = Writer()
    await page.transform()
    page.result = "Lieber Thomas"
    #expect(await page.transformer.again(with: Transform.builtIn[2]) == nil)
    #expect(page.transformer.change == .init(before: "hey thomas", after: "Lieber Thomas", transform: Transform.builtIn[2]))
    page.result = "Thomas"
    #expect(await page.transformer.again(with: Transform.builtIn[2], further: true) == nil)
    #expect(page.transformer.change?.before == "Lieber Thomas" && page.transformer.change?.after == "Thomas")
    page.isBroken = true
    #expect(await page.transformer.again(with: Transform.builtIn[2]) == "The text is too long")
    #expect(page.transformer.change?.after == "Thomas")
}

// MARK: Questions

@MainActor @Test func aQuestionStaysInItsPlace() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let asker = Asker(library: library) { question, excerpts, earlier in
        Ask.Answer(points: [.init(text: "\(question) \(excerpts.map(\.text).sorted().joined(separator: ",")) \(earlier.count)", sources: excerpts)])
    }
    let first = Dictation(date: Date(timeIntervalSince1970: 10), app: nil, raw: "", text: "Eins"), second = Dictation(date: Date(timeIntervalSince1970: 20), app: nil, raw: "", text: "Zwei")
    let entries = [LibraryEntry.dictation(first), .dictation(second)], project = Asker.Place(name: "Website", entries: [.dictation(second.date)])
    asker.ask("  Was? ", in: .everything, entries: entries)
    #expect(asker.question == "Was?")
    // One after the other.
    asker.ask("Und?", in: .everything, entries: entries)
    await until { asker.question == nil }
    asker.ask("Wo?", in: project, entries: entries)
    await until { asker.question == nil }
    asker.ask("Wo genau?", in: project, entries: entries)
    await until { asker.question == nil }
    asker.ask(" ", in: project, entries: entries)
    #expect(asker.question == nil)
    #expect(asker.exchanges(in: .everything).map(\.answer.text) == ["Was? Eins,Zwei 0"])
    #expect(asker.exchanges(in: project).map(\.answer.text) == ["Wo? Zwei 0", "Wo genau? Zwei 1"])
    let later = Asker(library: library) { _, _, _ in Ask.Answer(points: []) }
    #expect(later.exchanges.map(\.question) == ["Was?", "Wo?", "Wo genau?"])
    later.remove(later.exchanges[1])
    #expect(try ListStore<Ask.Exchange>("questions.json", folder: library).all().count == 2)
}

@MainActor @Test func aQuestionCanBeStoppedAndMayFail() async {
    struct Broken: LocalizedError { var errorDescription: String? { "No model" } }
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let asker = Asker(library: library) { question, _, _ in
        if question == "Lang?" { try await Task.sleep(for: .seconds(30)) }
        throw Broken()
    }
    asker.ask("Lang?", in: .everything, entries: [])
    asker.cancel()
    await until { asker.question == nil }
    #expect(asker.problem == nil && asker.exchanges.isEmpty)
    asker.ask("Kurz?", in: .everything, entries: [])
    await until { asker.question == nil }
    #expect(asker.problem == "No model")
}

// MARK: Calendar and meetings

private func event(_ id: String, in seconds: TimeInterval, link: String? = nil) -> UpcomingEvent {
    UpcomingEvent(id: id, title: id, start: .now.addingTimeInterval(seconds), end: .now.addingTimeInterval(seconds + 1_800), attendees: [], link: link.flatMap(URL.init(string:)))
}

@Test func theAddressOfACallIsFound() {
    #expect(UpcomingEvent.link(in: [nil, "Raum 3", "Join: https://us02web.zoom.us/j/123?pwd=abc. Bis gleich"])?.absoluteString.hasPrefix("https://us02web.zoom.us/j/123?pwd=abc") == true)
    #expect(UpcomingEvent.link(in: ["<https://teams.microsoft.com/l/meetup-join/19%3a>"])?.absoluteString == "https://teams.microsoft.com/l/meetup-join/19%3a")
    #expect(UpcomingEvent.link(in: ["https://meet.google.com/abc-defg-hij"])?.host() == "meet.google.com")
    // Nobody is sent to an address that only looks like one.
    #expect(UpcomingEvent.link(in: ["https://example.com/zoom.us/j/1", "https://evilzoom.us/j/1", "http://zoom.us/j/1", "https://zoom.us.example.com/j/1"]) == nil)
}

@Test func theDistanceReadsNaturally() {
    let now = Date.now
    func distance(_ seconds: TimeInterval) -> String {
        UpcomingEvent(id: "", title: "", start: now.addingTimeInterval(seconds), end: now, attendees: [], link: nil).distance(at: now)
    }
    #expect(distance(-30) == "now" && distance(20) == "in 1 min" && distance(720) == "in 12 min")
    #expect(distance(3_600) == "in 1 h" && distance(3_900) == "in 1 h 5 min")
}

@MainActor @Test func theNextMeetingIsAnnouncedOnce() {
    let calendar = MeetingCalendar(upcoming: [event("vorbei", in: -900), event("gleich", in: 30), event("später", in: 1_200)], isAllowed: true)
    #expect(calendar.next?.title == "gleich")
    #expect(calendar.due()?.title == "gleich" && calendar.due() == nil)
    #expect(calendar.due(at: .now.addingTimeInterval(1_160))?.title == "später")
    #expect(MeetingCalendar(upcoming: [event("morgen", in: 86_400)], isAllowed: true).next == nil)
}

@Test func pausesDoNotCount() throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let start = Date(timeIntervalSince1970: 1_000), meeting = try Meeting.create(MeetingInfo(title: "", start: start), in: library)
    var recording = MeetingController.Recording(meeting: meeting, start: start)
    #expect(recording.seconds(at: start + 60) == 60 && recording.resume(at: start + 60) == 0)
    recording.pausedAt = start + 60
    #expect(recording.isPaused && recording.seconds(at: start + 500) == 60)
    #expect(recording.resume(at: start + 160) == 100)
    #expect(recording.seconds(at: start + 170) == 70)
    recording.pausedAt = start + 200
    #expect(recording.resume(at: start + 205) == 5 && recording.seconds(at: start + 205) == 100)
    #expect(recording.pauses.map(\.at) == [60, 100] && recording.pauses.map(\.seconds) == [100, 5])
}

// MARK: Model

@MainActor @Test func anAnswerLeadsToItsSource() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library)
    let meeting = try sampleMeeting(in: library.appending(path: "Meetings"))
    await model.meetings.load()
    let dictation = Dictation(date: Date(timeIntervalSince1970: 10), app: nil, raw: "", text: "Der Testserver steht.")
    model.history.add(dictation)
    let note = try #require(model.notes.create(with: "Einkauf"))
    func source(_ id: EntryID, _ turn: Int? = nil) -> Ask.Excerpt { .init(id: id, title: "", date: .now, turn: turn, text: "") }

    model.open(source(.meeting(meeting.folder.lastPathComponent), 4))
    #expect(model.meetings.selection == model.meetings.entries[0].id && model.target == 4)
    let jumps = model.jumps
    model.open(source(.meeting(meeting.folder.lastPathComponent), 4))
    #expect(model.jumps == jumps + 1)
    model.open(source(.dictation(dictation.date)))
    #expect(model.meetings.selection == nil && model.isSearching && model.search == "Der Testserver steht.")
    model.open(source(.note(note.id)))
    #expect(model.page == .notes && model.openedNote == note.id && model.search.isEmpty)
    // Deleted since then.
    model.open(source(.meeting("weg")))
    model.open(source(.dictation(.distantPast)))
    #expect(model.page == .notes && model.search.isEmpty)
}

@MainActor @Test func theNumbersFollowEveryChange() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library)
    #expect(model.insights.words == 0)
    let dictation = Dictation(date: .now, app: "Mail", bundle: "com.apple.mail", raw: "", text: "Drei kurze Wörter", seconds: 2)
    model.history.add(dictation)
    #expect(model.insights.words == 3 && model.insights.groups.map(\.group) == [.email])
    model.language.change { $0.apps["com.apple.mail"] = .work }
    #expect(model.insights.groups.map(\.group) == [.work])
    try sampleMeeting(in: library.appending(path: "Meetings"))
    await model.meetings.load()
    #expect(model.insights.meetingCount == 1 && model.insights.people.map(\.name) == ["Anna"])
    model.delete(try #require(model.history.dictations.first))
    #expect(model.insights.words == 0)
}

/// Without a microphone, the note is there to be typed.
@MainActor @Test func aNoteWithoutAMicrophoneIsWritten() throws {
    struct Broken: LocalizedError { var errorDescription: String? { "Broken" } }
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library, microphone: { _ in throw Broken() })
    model.speakNote()
    #expect(model.notes.all.count == 1 && model.noteTakesFocus && model.bar.content == .message("Broken"))
}

@MainActor @Test func shortcutsDoWhatTheySay() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    var microphones = 0
    let model = AppModel(library: library, microphone: { _ in
        microphones += 1
        return { microphones -= 1 }
    })
    // One press opens a note and listens, the next one finishes it.
    model.perform(.note)
    let note = try #require(model.notes.all.first)
    #expect(model.notes.all.count == 1 && model.noteRequest == note.id && !model.noteTakesFocus)
    #expect(model.bar.purpose == .note(note.id) && microphones == 1)
    model.perform(.note)
    #expect(model.notes.all.count == 1 && model.bar.purpose == nil)
    await until { microphones == 0 && !model.dictation.isBusy(with: note.id) }
    // Nothing was said. The window is still open for typing, and without a word the note goes with it.
    #expect(model.notes.all.count == 1)
    model.notes.inWindows.remove(note.id)
    model.tidy(note.id)
    #expect(model.notes.all.isEmpty)
    model.perform(.changes)
    #expect(model.changesRequests == 1)
    // Pasting waits until the keys are up.
    model.perform(.pasteLast, .down)
    #expect(model.bar.content == .resting)
    model.perform(.pasteLast, .up)
    #expect(model.bar.content == .message("Nothing dictated yet"))
}

@MainActor @Test func aProjectIsMadeForWhatIsDropped() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library, dictations: [Dictation(date: Date(timeIntervalSince1970: 10), app: nil, raw: "", text: "a")])
    let revision = model.projects.revision
    model.createProject(with: [.entry(DraggedEntry(item: model.entries[0].id, text: "a"))])
    let project = try #require(model.projects.all.first)
    #expect(project.items == [.dictation(Date(timeIntervalSince1970: 10))] && model.page == .project(project.id) && model.namesProject == project.id)
    #expect(model.projects.revision > revision)
}
