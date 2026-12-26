import AVFoundation
import AppKit
import MurmelCore
import os

/// All dictations with their sound, and what the user can do with them later.
@MainActor @Observable final class History {
    private(set) var dictations: [Dictation] = [] { didSet { revision += 1 } }
    /// Counts the changes, so that numbers are not worked out again without need.
    private(set) var revision = 0
    /// The moments whose sound is still there.
    private(set) var sounds: Set<Date> = []
    private(set) var playing: Date?
    /// Being written again.
    private(set) var retrying: Set<Date> = []
    var problem: String?

    /// False while the list cannot be read. Nobody knows then which recordings have no text yet.
    @ObservationIgnored private var isComplete = true
    @ObservationIgnored private var lastDate = Date.distantPast
    @ObservationIgnored private let log: DictationLog
    @ObservationIgnored private let files: DictationSounds
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var end: Task<Void, Never>?
    /// Writes the text again, exactly like the first time.
    @ObservationIgnored var write: (_ samples: [Float], _ old: Dictation) async throws -> Dictation = { _, old in old }

    init(library: URL = Folders.library, dictations: [Dictation] = []) {
        log = DictationLog(folder: library)
        files = DictationSounds(folder: library)
        self.dictations = dictations
        sounds = files.all()
    }

    func load() async {
        let (log, files) = (log, files)
        sounds = await Task.detached { files.all() }.value
        isComplete = false
        do {
            let found = try await Task.detached { try log.all() }.value, known = Set(found.map(\.date))
            // Murmel ended before the text was written. The sound can still become one.
            let lost = sounds.subtracting(known).map { Dictation(date: $0, app: nil, raw: "", text: "", state: .failed) }
            dictations = (found + lost).sorted { $0.date > $1.date }
            isComplete = true
        } catch { report(error) }
    }

    /// Without the ones that were cancelled or failed and cannot be brought back any more.
    var visible: [Dictation] { dictations.filter { $0.state == nil || sounds.contains($0.date) } }

    subscript(date: Date) -> Dictation? { dictations.first { $0.date == date } }

    /// A moment that no other dictation has. The files know whole seconds only.
    func freeDate(_ now: Date = .now) -> Date {
        // The one before may still be on its way into the list.
        var date = max(Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)), lastDate + 1)
        while dictations.contains(where: { $0.date == date }) || sounds.contains(date) { date += 1 }
        lastDate = date
        return date
    }

    /// Adds a dictation or replaces the one of the same moment.
    func add(_ dictation: Dictation) {
        perform { try log.add(dictation) }
        dictations.removeAll { $0.date == dictation.date }
        let place = dictations.firstIndex { $0.date < dictation.date } ?? dictations.endIndex
        dictations.insert(dictation, at: place)
    }

    /// Writing the sound takes a moment, so it happens beside everything else.
    func keep(_ samples: [Float], for date: Date) async {
        let files = files
        do {
            try await Task.detached { try files.save(samples, for: date) }.value
            sounds.insert(date)
        } catch { report(error) }
    }

    /// At once, because the app quits.
    func keepNow(_ samples: [Float], for date: Date) { perform { try files.save(samples, for: date) } }

    /// Ordinary sounds stay as long as the user wants, the ones without a text always for two weeks: they are the only copy.
    func old(keeping days: Int, now: Date = .now) -> [Date] {
        guard isComplete else { return [] }
        let unwritten = Set(dictations.filter { $0.state != nil }.map(\.date))
        return sounds.filter { now.timeIntervalSince($0) > Double(unwritten.contains($0) ? 14 : days) * 86_400 }
    }
    func clean(keeping days: Int, now: Date = .now) { for date in old(keeping: days, now: now) { removeSound(date) } }

    func removeSound(_ date: Date) {
        if playing == date { stop() }
        perform { try files.remove(date) }
        sounds.remove(date)
    }

    func file(_ date: Date) -> URL { files.file(date) }

    // MARK: What a row offers

    func delete(_ dictation: Dictation) {
        removeSound(dictation.date)
        perform { try log.remove(dictation.date) }
        dictations.removeAll { $0.date == dictation.date }
    }

    func deleteSounds() { for date in sounds { removeSound(date) } }

    func deleteAll() {
        deleteSounds()
        perform { try log.removeAll() }
        dictations = []
    }

    /// The words the user corrected; the caller decides whether to learn them.
    func edit(_ dictation: Dictation, to text: String) -> [WordEntry] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != dictation.text else { return [] }
        var changed = dictation
        changed.text = text
        add(changed)
        let checker = NSSpellChecker.shared
        return Corrections.learn(from: dictation.text, to: text) { word in
            // Known in one of the two languages is enough. Names are not in there.
            ["de", "en"].contains { checker.checkSpelling(of: word, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound }
        }
    }

    func retry(_ dictation: Dictation) async {
        guard sounds.contains(dictation.date), retrying.insert(dictation.date).inserted else { return }
        defer { retrying.remove(dictation.date) }
        do {
            let files = files, date = dictation.date
            let samples = try await Task.detached { try files.samples(for: date) }.value
            let new = try await write(samples, dictation)
            // It may have been deleted in the meantime.
            if self[date] != nil { add(new) }
        } catch { report(error) }
    }

    func toggle(_ date: Date) {
        let wasPlaying = playing == date
        stop()
        guard !wasPlaying else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: file(date))
            self.player = player
            playing = date
            player.play()
            end = Task {
                try? await Task.sleep(for: .seconds(player.duration + 0.2))
                if !Task.isCancelled { stop() }
            }
        } catch { report(error) }
    }

    func stop() {
        end?.cancel()
        player?.stop()
        player = nil
        playing = nil
    }

    private func perform(_ work: () throws -> Void) { do { try work() } catch { report(error) } }

    private func report(_ error: any Error) {
        problem = error.localizedDescription
        Logger(subsystem: "Murmel", category: "history").error("\(error.localizedDescription)")
    }
}
