import Foundation
import MurmelCore
import Testing
@testable import Murmel

/// Waits until something has happened. Everything here runs without a microphone and without a model.
@MainActor func until(_ what: String = "", _ condition: () -> Bool, at place: SourceLocation = #_sourceLocation) async {
    for _ in 0..<600 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Waited in vain \(what)", sourceLocation: place)
}

private let mail = DictationController.Target(pid: 1, name: "Mail", bundle: "com.apple.mail")
private let notes = DictationController.Target(pid: 2, name: "Notes", bundle: "com.apple.Notes")
/// A second of a voice.
private let speech = [Float](repeating: 0.1, count: 16_000)

/// The Mac around a dictation.
@MainActor private final class Desk {
    struct Broken: LocalizedError { var errorDescription: String? { "Broken" } }

    let library = temporaryLibrary()
    let history: History, bar = BarModel(), keys = KeyMonitor(escape: nil)
    private(set) var dictation: DictationController!
    var front: DictationController.Target? = mail
    var heard = ["Wir treffen uns am Mittwoch."]
    var isBroken = false, hasMicrophone = true, mayInsert = true
    /// Writing waits until this is false.
    var isSlow = false
    var selection: String?
    var soundDays = 14
    private(set) var inserted: [Passage] = [], copied: [Passage] = [], chimes: [Chime] = [], asked: [String] = []
    /// The notes that exist, and what was spoken into them.
    var spoken: [Note.ID: [String]] = ["Idee": []]
    private(set) var returns = 0, isMuted = false, microphones = 0
    private var handler: SampleHandler?

    init(silence: TimeInterval = 60) {
        history = History(library: library)
        var tools = DictationController.Tools(
            transcribe: { [unowned self] _ in try await transcribe() },
            clean: { text, _ in text.replacingOccurrences(of: "ähm ", with: "") },
            rewrite: { text, _ in text },
            command: { [unowned self] in try await command($0, $1) },
            prepare: {},
            composer: { Composer(words: [], snippets: [], style: StyleSettings()) },
            record: { [unowned self] handler in
                guard hasMicrophone else { throw Broken() }
                self.handler = handler
                microphones += 1
                // The end of a recording can come after the end of a test.
                return { [weak self] in self?.microphones -= 1 }
            },
            front: { [weak self] in self?.front },
            selection: { [unowned self] in selection },
            insert: { [unowned self] in
                guard mayInsert else { return false }
                inserted.append($0)
                return true
            },
            addToNote: { [unowned self] in
                guard spoken[$1] != nil else { return false }
                spoken[$1]!.append($0.plain)
                return true
            },
            pressReturn: { [unowned self] in returns += 1 },
            copy: { [unowned self] in copied.append($0) },
            play: { [unowned self] in chimes.append($0) },
            mute: { [unowned self] in
                isMuted = true
                return { [unowned self] in isMuted = false }
            },
            soundDays: { [unowned self] in soundDays })
        tools.tail = .milliseconds(1)
        tools.silence = silence
        dictation = DictationController(history: history, bar: bar, tools: tools, keys: keys)
    }

    deinit { try? FileManager.default.removeItem(at: library) }

    private func transcribe() async throws -> String {
        while isSlow { try await Task.sleep(for: .milliseconds(2)) }
        if isBroken { throw Broken() }
        return heard.count > 1 ? heard.removeFirst() : heard[0]
    }

    private func command(_ spoken: String, _ text: String?) async throws -> String {
        asked.append(spoken + "|" + (text ?? "-"))
        return "Kürzer."
    }

    func hear(_ samples: [Float] = speech) { handler?(samples, 0) }

    /// A whole dictation, hands-free.
    func speak(_ samples: [Float] = speech) {
        dictation.toggle()
        hear(samples)
        dictation.toggle()
    }

    /// Nothing is being written any more.
    func done() async { await until("for the end") { self.dictation.waiting == 0 && self.microphones == 0 } }
    func tap(_ title: String) throws { try #require(bar.actions.first { $0.title == title }).run() }
}

@MainActor @Test func aDictationIsWrittenAndInserted() async {
    let desk = Desk()
    desk.heard = ["ähm Wir treffen uns am Mittwoch."]
    desk.dictation.toggle()
    #expect(desk.bar.content == .recording && desk.isMuted && desk.keys.hasEscape)
    desk.hear()
    await until { desk.bar.levels.last! > 0 }
    #expect(desk.bar.isHandsFree && desk.bar.seconds == 1)
    desk.dictation.toggle()
    #expect(desk.bar.content == .working("Writing") && !desk.isMuted)
    await desk.done()
    #expect(desk.inserted.map(\.plain) == ["Wir treffen uns am Mittwoch."])
    #expect(desk.chimes == [.start, .stop])
    #expect(desk.bar.content == .resting && !desk.keys.hasEscape)
    let entry = desk.history.dictations[0]
    #expect(entry.app == "Mail" && entry.bundle == "com.apple.mail" && entry.seconds == 1 && entry.edits == 1)
    #expect(entry.raw == "ähm Wir treffen uns am Mittwoch." && desk.history.sounds == [entry.date])
}

@MainActor @Test func theKeyRecordsAsLongAsItIsHeld() async throws {
    let desk = Desk()
    desk.keys.handle(.down)
    #expect(desk.dictation.isRecording && !desk.keys.isHandsFree)
    desk.hear()
    try await Task.sleep(for: .milliseconds(320))
    // The bar waits a moment, because the key also types characters such as "@".
    await until { desk.bar.content == .recording }
    desk.keys.handle(.up)
    await desk.done()
    #expect(desk.inserted.count == 1)
}

@MainActor @Test func typingWithTheKeyLeavesNoTrace() async throws {
    let desk = Desk()
    desk.keys.handle(.down)
    desk.keys.handle(.otherKey)
    desk.keys.handle(.up)
    try await Task.sleep(for: .milliseconds(200))
    await until { desk.microphones == 0 }
    #expect(!desk.dictation.isRecording && desk.bar.content == .resting)
    #expect(desk.history.dictations.isEmpty && desk.inserted.isEmpty && !desk.chimes.contains(.cancel))
}

@MainActor @Test func aCancelledDictationComesBackWithUndo() async throws {
    let desk = Desk()
    desk.dictation.toggle()
    desk.hear()
    desk.dictation.cancel()
    await until { !desk.history.dictations.isEmpty }
    #expect(desk.chimes == [.start, .cancel] && desk.bar.content == .message("Cancelled") && desk.inserted.isEmpty)
    #expect(desk.history.dictations[0].state == .cancelled && desk.history.visible.count == 1)
    try desk.tap("Undo")
    await desk.done()
    #expect(desk.inserted.map(\.plain) == ["Wir treffen uns am Mittwoch."])
    #expect(desk.history.dictations.map(\.state) == [nil])
}

@MainActor @Test func aSlipOfTheFingerIsForgotten() async throws {
    let desk = Desk()
    desk.dictation.toggle()
    desk.hear(Array(speech.prefix(4_000)))
    desk.dictation.cancel()
    try await Task.sleep(for: .milliseconds(60))
    #expect(desk.bar.content == .resting && desk.history.dictations.isEmpty)
}

@MainActor @Test func escapeStopsTheWriting() async throws {
    let desk = Desk()
    desk.isSlow = true
    desk.speak()
    #expect(desk.keys.hasEscape)
    desk.keys.handle(.escape)
    await desk.done()
    #expect(desk.inserted.isEmpty && desk.bar.content == .message("Cancelled") && !desk.keys.hasEscape)
    #expect(desk.history.dictations.map(\.state) == [.cancelled])
    desk.isSlow = false
    try desk.tap("Undo")
    await desk.done()
    #expect(desk.inserted.count == 1 && desk.history.dictations.map(\.state) == [nil])
}

@MainActor @Test func aFailedDictationCanBeTriedAgain() async throws {
    let desk = Desk()
    desk.isBroken = true
    desk.soundDays = 0
    desk.speak()
    await desk.done()
    #expect(desk.bar.content == .message("Not written") && desk.history.dictations.map(\.state) == [.failed])
    #expect(desk.history.sounds.count == 1)
    desk.isBroken = false
    try desk.tap("Try Again")
    await desk.done()
    #expect(desk.inserted.count == 1 && desk.history.dictations.map(\.state) == [nil])
    // The user wants no sounds to stay, and now there is a text.
    #expect(desk.history.sounds.isEmpty)
}

@MainActor @Test func theHistoryWritesASoundAgain() async throws {
    let desk = Desk()
    desk.isBroken = true
    desk.speak()
    await desk.done()
    desk.isBroken = false
    await desk.history.retry(desk.history.dictations[0])
    #expect(desk.history.dictations[0].text == "Wir treffen uns am Mittwoch." && desk.history.dictations[0].state == nil)
    #expect(desk.history.dictations[0].app == "Mail" && desk.inserted.isEmpty)
}

@MainActor @Test func silenceIsNotADictation() async {
    let desk = Desk()
    desk.speak([Float](repeating: 0, count: 32_000))
    await desk.done()
    #expect(desk.history.dictations.isEmpty && desk.inserted.isEmpty && desk.bar.content == .resting)
}

@MainActor @Test func aCoughIsNotWorthAMessageButASentenceIs() async {
    let desk = Desk()
    desk.heard = [""]
    desk.speak()
    await desk.done()
    #expect(desk.history.dictations.isEmpty && desk.history.sounds.isEmpty && desk.bar.content == .resting)
    desk.speak([Float](repeating: 0.1, count: 16_000 * 4))
    await desk.done()
    #expect(desk.history.dictations.map(\.state) == [.failed] && desk.bar.content == .message("No words recognised"))
}

@MainActor @Test func theTextNeverLandsInAnotherApp() async {
    let desk = Desk()
    desk.isSlow = true
    desk.speak()
    desk.front = notes
    desk.isSlow = false
    await desk.done()
    #expect(desk.inserted.isEmpty && desk.copied.map(\.plain) == ["Wir treffen uns am Mittwoch."])
    #expect(desk.bar.content == .message("Copied. Press ⌘V") && desk.history.dictations[0].app == "Mail")
}

@MainActor @Test func withoutThePermissionTheTextIsCopied() async {
    let desk = Desk()
    desk.mayInsert = false
    desk.speak()
    await desk.done()
    #expect(desk.bar.content == .message("Copied. Press ⌘V") && desk.history.dictations.count == 1)
}

@MainActor @Test func theNextSentenceGetsASpace() async {
    let desk = Desk()
    for _ in 0..<2 { desk.speak(); await desk.done() }
    #expect(desk.inserted.map(\.plain) == ["Wir treffen uns am Mittwoch.", " Wir treffen uns am Mittwoch."])
    // The user clicked somewhere else.
    desk.keys.received(.leftMouseDown, code: 0, flags: 0)
    desk.speak()
    await desk.done()
    #expect(desk.inserted.last?.plain == "Wir treffen uns am Mittwoch.")
    desk.front = notes
    desk.speak()
    await desk.done()
    #expect(desk.inserted.last?.plain == "Wir treffen uns am Mittwoch.")
}

@MainActor @Test func dictationsAreWrittenInTheirOrder() async {
    let desk = Desk()
    desk.heard = ["Eins.", "Zwei.", "Drei."]
    desk.isSlow = true
    for _ in 0..<3 { desk.speak() }
    #expect(desk.dictation.waiting == 3)
    desk.isSlow = false
    await desk.done()
    #expect(desk.inserted.map { $0.plain.trimmingCharacters(in: .whitespaces) } == ["Eins.", "Zwei.", "Drei."])
    #expect(Set(desk.history.dictations.map(\.date)).count == 3)
}

@MainActor @Test func pressEnterSendsTheText() async {
    let desk = Desk()
    desk.heard = ["Bin gleich da. Drück Enter."]
    desk.speak()
    await desk.done()
    #expect(desk.inserted.map(\.plain) == ["Bin gleich da."] && desk.returns == 1)
    // The next one is a new message and starts without a space.
    desk.heard = ["Bis später."]
    desk.speak()
    await desk.done()
    #expect(desk.inserted.last?.plain == "Bis später.")
}

@MainActor @Test func aPauseIsNotRecorded() async {
    let desk = Desk()
    desk.dictation.toggle()
    desk.hear()
    desk.dictation.togglePause()
    #expect(desk.bar.isPaused && desk.microphones == 0 && desk.dictation.isRecording)
    desk.dictation.togglePause()
    #expect(!desk.bar.isPaused && desk.microphones == 1)
    desk.hear()
    desk.dictation.toggle()
    await desk.done()
    #expect(desk.history.dictations[0].seconds == 2)
}

@MainActor @Test func goingOnWithoutAMicrophoneSaysWhy() async {
    let desk = Desk()
    desk.dictation.toggle()
    desk.hear()
    desk.dictation.togglePause()
    desk.hasMicrophone = false
    desk.dictation.togglePause()
    #expect(desk.bar.content == .message("Broken") && desk.bar.isPaused && desk.dictation.isRecording)
    // What was said so far is not lost.
    desk.dictation.toggle()
    await desk.done()
    #expect(desk.inserted.count == 1)
}

@MainActor @Test func theBarOfARecordingComesBackAfterAMessage() async {
    let bar = BarModel()
    bar.show(.recording)
    bar.purpose = .text
    bar.interrupt("Broken", for: .milliseconds(20))
    #expect(bar.content == .message("Broken"))
    await until { bar.content == .recording }
}

@MainActor @Test func aPausedDictationCanBeFinished() async {
    let desk = Desk()
    desk.dictation.toggle()
    desk.hear()
    desk.dictation.togglePause()
    desk.dictation.toggle()
    await desk.done()
    #expect(desk.inserted.count == 1 && !desk.bar.isPaused)
}

// MARK: Spoken notes

@MainActor @Test func aSpokenNoteGoesIntoItsNote() async {
    let desk = Desk()
    var ended: [Note.ID] = []
    desk.dictation.onNoteEnd = { ended.append($0) }
    desk.dictation.speak(into: "Idee")
    #expect(desk.bar.content == .recording && desk.bar.purpose == .note("Idee") && desk.bar.isHandsFree && desk.dictation.isBusy(with: "Idee"))
    desk.hear()
    // The user goes on in another app meanwhile.
    desk.front = notes
    desk.dictation.toggle()
    #expect(desk.dictation.written == ["Idee"] && desk.dictation.isBusy(with: "Idee"))
    await desk.done()
    #expect(desk.spoken["Idee"] == ["Wir treffen uns am Mittwoch."] && desk.inserted.isEmpty && desk.copied.isEmpty)
    #expect(desk.dictation.written.isEmpty && !desk.dictation.isBusy(with: "Idee") && ended == ["Idee"] && desk.bar.content == .resting)
    // The words are safe a second time, with their sound.
    #expect(desk.history.dictations.map(\.app) == ["Murmel"] && desk.history.sounds.count == 1)
    // The next dictation goes to the cursor again.
    desk.speak()
    await desk.done()
    #expect(desk.inserted.count == 1 && desk.spoken["Idee"]?.count == 1)
}

@MainActor @Test func aCancelledNoteCanBeBroughtBack() async throws {
    let desk = Desk()
    var ended = 0
    desk.dictation.onNoteEnd = { _ in ended += 1 }
    desk.dictation.speak(into: "Idee")
    desk.hear()
    desk.dictation.cancel()
    #expect(ended == 1 && !desk.dictation.isBusy(with: "Idee"))
    await until { !desk.bar.actions.isEmpty }
    try desk.tap("Undo")
    await desk.done()
    #expect(desk.spoken["Idee"]?.count == 1 && desk.inserted.isEmpty)
}

@MainActor @Test func aNoteThatIsGoneGivesItsWordsToTheClipboard() async {
    let desk = Desk()
    desk.dictation.speak(into: "Idee")
    desk.hear()
    desk.spoken = [:]
    desk.dictation.toggle()
    await desk.done()
    #expect(desk.copied.map(\.plain) == ["Wir treffen uns am Mittwoch."] && desk.bar.content == .message("The note is gone. Copied"))
}

/// Unlike a dictation, a note is still the right place after a long silence. And nothing is sent from it.
@MainActor @Test func aForgottenNoteStillGetsItsWords() async {
    let desk = Desk(silence: 0.05)
    desk.heard = ["Milch kaufen. Press enter."]
    desk.dictation.speak(into: "Idee")
    desk.hear()
    try? await Task.sleep(for: .milliseconds(80))
    desk.hear([Float](repeating: 0, count: 1_600))
    await until { !desk.dictation.isRecording }
    await desk.done()
    #expect(desk.spoken["Idee"] == ["Milch kaufen."] && desk.returns == 0 && desk.copied.isEmpty)
}

@MainActor @Test func aSecondRecordingDoesNotStartOverTheFirst() {
    let desk = Desk()
    desk.dictation.toggle()
    desk.dictation.speak(into: "Idee")
    #expect(desk.bar.purpose == .text && desk.microphones == 1)
    let deaf = Desk()
    deaf.hasMicrophone = false
    deaf.dictation.speak(into: "Idee")
    #expect(!deaf.dictation.isRecording && deaf.bar.purpose == nil && deaf.bar.content == .message("Broken"))
}

@MainActor @Test func aForgottenDictationEndsByItself() async {
    let desk = Desk(silence: 0.05)
    desk.dictation.toggle()
    desk.hear()
    await until { desk.bar.seconds == 1 }
    try? await Task.sleep(for: .milliseconds(80))
    desk.hear([Float](repeating: 0, count: 1_600))
    await until { !desk.dictation.isRecording }
    await desk.done()
    #expect(!desk.keys.isHandsFree && desk.inserted.isEmpty && desk.copied.count == 1)
}

@MainActor @Test func withoutAMicrophoneNothingStarts() {
    let desk = Desk()
    desk.hasMicrophone = false
    desk.dictation.toggle()
    #expect(!desk.dictation.isRecording && desk.bar.content == .message("Broken") && !desk.keys.isHandsFree && !desk.isMuted)
}

@MainActor @Test func aCommandChangesTheSelection() async {
    let desk = Desk()
    desk.heard = ["Mach das kürzer."]
    desk.selection = "Ein langer Text."
    desk.dictation.command(.down)
    desk.dictation.command(.up)
    desk.hear()
    await until { desk.bar.isHandsFree }
    #expect(desk.dictation.isRecording)
    desk.dictation.command(.down)
    desk.dictation.command(.up)
    #expect(desk.bar.content == .working("Editing"))
    await desk.done()
    #expect(desk.asked == ["Mach das kürzer.|Ein langer Text."] && desk.inserted.map(\.plain) == ["Kürzer."])
    #expect(desk.history.dictations[0].raw == "Mach das kürzer." && desk.history.dictations[0].text == "Kürzer.")
    #expect(desk.history.dictations[0].isCommand == true && desk.history.dictations[0].wordCount == 3)
}

@MainActor @Test func aCancelledCommandIsNotADictation() async {
    let desk = Desk()
    desk.dictation.command(.down)
    desk.hear()
    desk.dictation.cancel()
    await until { desk.bar.content == .message("Cancelled") }
    #expect(desk.history.dictations.isEmpty && desk.history.sounds.isEmpty)
}

@MainActor @Test func aMessageNeverHidesARunningRecording() async {
    let desk = Desk()
    desk.speak()
    await desk.done()
    desk.dictation.toggle()
    desk.hear()
    // For example a transform that was started before, or ⌃⌥C.
    desk.bar.tell("Polish done")
    desk.bar.show(.working("Polish"))
    desk.bar.rest()
    desk.dictation.copyLast()
    #expect(desk.bar.content == .recording && desk.copied.count == 1)
    desk.dictation.toggle()
    await desk.done()
    #expect(desk.bar.content == .resting && desk.inserted.count == 2)
}

@MainActor @Test func theBarWorksUntilTheLastTextIsWritten() async {
    let desk = Desk()
    desk.isSlow = true
    desk.speak()
    desk.speak()
    desk.isSlow = false
    await until { desk.inserted.count == 1 }
    desk.isSlow = true
    await until { desk.dictation.waiting == 1 }
    #expect(desk.bar.content == .working("Writing"))
    desk.isSlow = false
    await desk.done()
    #expect(desk.bar.content == .resting)
}

@MainActor @Test func theLastDictationIsKnownAfterANewStart() async {
    let desk = Desk()
    desk.history.add(Dictation(date: Date(timeIntervalSince1970: 10), app: nil, raw: "a", text: "Von gestern."))
    desk.history.add(Dictation(date: Date(timeIntervalSince1970: 20), app: nil, raw: "", text: "", state: .cancelled))
    desk.dictation.pasteLast()
    await until { desk.inserted.map(\.plain) == ["Von gestern."] }
}

@MainActor @Test func aRetryWithoutWordsKeepsTheOldEntry() async {
    let desk = Desk()
    desk.isBroken = true
    desk.speak()
    await desk.done()
    desk.isBroken = false
    desk.heard = [""]
    await desk.history.retry(desk.history.dictations[0])
    #expect(desk.history.dictations.map(\.state) == [.failed] && desk.history.problem == "No words recognised")
}

@MainActor @Test func theLastDictationCanBePastedAndCopied() async {
    let desk = Desk()
    desk.dictation.pasteLast()
    #expect(desk.bar.content == .message("Nothing dictated yet"))
    desk.speak()
    await desk.done()
    desk.dictation.pasteLast()
    await until { desk.inserted.count == 2 }
    desk.dictation.copyLast()
    #expect(desk.inserted[1].plain == "Wir treffen uns am Mittwoch." && desk.copied.count == 1 && desk.bar.content == .message("Copied"))
}

@MainActor @Test func quittingLosesNothing() async throws {
    let desk = Desk()
    desk.isSlow = true
    desk.speak()
    desk.dictation.toggle()
    desk.hear()
    desk.dictation.stopForQuitting()
    #expect(!desk.isMuted && desk.history.dictations.map(\.state) == [.cancelled, .cancelled])
    let later = History(library: desk.library)
    await later.load()
    #expect(later.visible.count == 2)
    desk.isSlow = false
    await until { desk.dictation.waiting == 0 }
}
