import Foundation
import Synchronization

public struct Speaker: Codable, Sendable, Identifiable, Equatable {
    /// 0 is the user; the others follow in the order they first spoke.
    public let id: Int
    /// Confirmed by the user.
    public var name: String?
    public var guess: NameGuess?

    public init(id: Int, name: String? = nil, guess: NameGuess? = nil) {
        self.id = id
        self.name = name
        self.guess = guess
    }

    /// A guess is marked with a question mark until the user confirms it.
    public var label: String {
        name ?? guess.map { "\($0.name)?" } ?? (id == 0 ? "Me" : "Speaker \(id)")
    }
}

public struct NameGuess: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable { case voice, introduction }
    public let name: String
    public let source: Source
    /// What the speaker said when the name comes from the conversation.
    public let quote: String?

    public init(name: String, source: Source, quote: String? = nil) {
        self.name = name
        self.source = source
        self.quote = quote
    }
}

/// Something one speaker said without a long pause. Times are seconds since the start of the recording.
public struct Turn: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let speaker: Int
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String

    public init(id: Int, speaker: Int, start: TimeInterval, end: TimeInterval, text: String) {
        self.id = id
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }

    public var clock: String {
        let seconds = Int(start)
        let short = String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
        return seconds >= 3600 ? "\(seconds / 3600):\(short)" : short
    }
}

public struct Transcript: Codable, Sendable, Equatable {
    public var speakers: [Speaker]
    public var turns: [Turn]

    public init(speakers: [Speaker], turns: [Turn]) {
        self.speakers = speakers
        self.turns = turns
    }

    public static let empty = Transcript(speakers: [], turns: [])

    public func label(_ speaker: Int) -> String {
        speakers.first { $0.id == speaker }?.label ?? Speaker(id: speaker).label
    }

    /// Names that Murmel has guessed and nobody has confirmed.
    public var unconfirmed: [String] { speakers.filter { $0.name == nil }.compactMap { $0.guess?.name } }

    /// Summaries use plain names. This adds the question mark to a guessed one.
    public func marked(_ name: String) -> String { unconfirmed.contains(name) ? "\(name)?" : name }

    public var markdown: String {
        turns.map { "**\(label($0.speaker))** [\($0.clock)]\n\($0.text)\n" }.joined(separator: "\n")
    }
}

public struct MeetingInfo: Codable, Sendable, Equatable {
    public var title: String
    public let start: Date
    public var end: Date?
    public let app: String?
    /// From the calendar event, offered as names for the speakers.
    public var attendees: [String]
    /// What is missing in the recording, for example because the microphone was gone for a while.
    public var warning: String?
    /// Why the work after the meeting stopped. It is then repeated only when the user asks for it.
    public var failure: String?
    /// The name of the sound file this meeting was made from.
    public var source: String?
    public var pauses: [Pause]?

    /// `at` counts the recorded seconds before the pause.
    public struct Pause: Codable, Sendable, Equatable {
        public let at: TimeInterval
        public let seconds: TimeInterval

        public init(at: TimeInterval, seconds: TimeInterval) {
            self.at = at
            self.seconds = seconds
        }
    }

    /// How long was recorded; nil while the meeting runs.
    public var seconds: TimeInterval? {
        end.map { max(0, $0.timeIntervalSince(start) - (pauses ?? []).reduce(0) { $0 + $1.seconds }) }
    }

    public init(title: String, start: Date, end: Date? = nil, app: String? = nil, attendees: [String] = []) {
        self.title = title
        self.start = start
        self.end = end
        self.app = app
        self.attendees = attendees
    }
}

/// One meeting is one folder of plain files:
/// `meeting.json`, `notes.md`, `live.jsonl` (written while people speak), `transcript.json` and `transcript.md`,
/// `summaries/1.json`, `2.json`, … (every version is kept), `summary.md` (the newest), `audio.m4a`, `Pictures/`.
public struct Meeting: Sendable, Identifiable, Hashable {
    public let folder: URL
    public var id: URL { folder }

    public enum Track: String, Sendable, CaseIterable { case me, others }

    public init(folder: URL) {
        self.folder = folder
    }

    public static var library: URL { Folders.library.appending(path: "Meetings", directoryHint: .isDirectory) }

    public static func create(_ info: MeetingInfo, in library: URL = Meeting.library) throws -> Meeting {
        let day = Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))-\(minute: .twoDigits)",
            timeZone: .current, calendar: .current)
        let title = info.title.replacing(/[\/:\\\n]/, with: "-").prefix(60)
        let name = "\(info.start.formatted(day)) \(title)".trimmingCharacters(in: .whitespaces)
        var folder = library.appending(path: name, directoryHint: .isDirectory)
        var copy = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = library.appending(path: "\(name) \(copy)", directoryHint: .isDirectory)
            copy += 1
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let meeting = Meeting(folder: folder)
        try meeting.save(info)
        return meeting
    }

    /// Newest first.
    public static func all(in library: URL = Meeting.library) -> [Meeting] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)) ?? []
        return folders.filter { FileManager.default.fileExists(atPath: $0.appending(path: "meeting.json").path) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map { Meeting(folder: URL(filePath: $0.path, directoryHint: .isDirectory)) }
    }

    // MARK: Files

    private func file(_ name: String) -> URL { folder.appending(path: name) }

    private func read<Value: Decodable>(_ name: String) -> Value? {
        guard let data = try? Data(contentsOf: file(name)) else { return nil }
        return try? JSON.decoder.decode(Value.self, from: data)
    }

    private func write(_ value: some Encodable, to name: String) throws {
        try JSON.file.encode(value).write(to: file(name), options: .atomic)
    }

    public var info: MeetingInfo? { read("meeting.json") }
    public func save(_ info: MeetingInfo) throws { try write(info, to: "meeting.json") }

    public var notes: String { (try? String(contentsOf: file("notes.md"), encoding: .utf8)) ?? "" }
    public func save(notes: String) throws { try Data(notes.utf8).write(to: file("notes.md"), options: .atomic) }

    /// The final transcript, once it exists.
    public var transcript: Transcript? { read("transcript.json") }
    public func save(_ transcript: Transcript) throws {
        try write(transcript, to: "transcript.json")
        try Data(transcript.markdown.utf8).write(to: file("transcript.md"), options: .atomic)
    }

    /// The voices of this meeting, kept so that a name given later can be learned.
    public var voicePrints: [Int: [Float]] { read("voices.json") ?? [:] }
    func save(voicePrints: [Int: [Float]]) throws { try JSON.line.encode(voicePrints).write(to: file("voices.json"), options: .atomic) }

    public var liveTurns: [Turn] {
        guard let data = try? Data(contentsOf: file("live.jsonl")) else { return [] }
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? JSON.decoder.decode(Turn.self, from: $0) }
            .sorted { $0.start < $1.start }
    }
    public func add(live turn: Turn) throws {
        try JSON.add(turn, to: file("live.jsonl"))
    }

    /// Every version, the oldest first.
    public var summaryVersions: [Int] {
        ((try? FileManager.default.contentsOfDirectory(atPath: file("summaries").path)) ?? [])
            .compactMap { Int($0.replacing(".json", with: "")) }.sorted()
    }
    public var summary: Summary? { summaryVersions.last.flatMap(summary(version:)) }
    public func summary(version: Int) -> Summary? { read("summaries/\(version).json") }
    /// Adds a version. Earlier ones stay.
    public func add(_ summary: Summary, transcript: Transcript) throws {
        try FileManager.default.createDirectory(at: file("summaries"), withIntermediateDirectories: true)
        try write(summary, to: "summaries/\((summaryVersions.last ?? 0) + 1).json")
        try saveSummaryText(summary, transcript: transcript)
    }
    /// The window and the work after a meeting change the same files. Each change reads, changes and writes in one go.
    private static let changes = Mutex<Void>(())

    public func update(_ change: (inout MeetingInfo) -> Void) throws {
        try Self.changes.withLock { _ in
            guard var info else { return }
            change(&info)
            try save(info)
        }
    }

    /// After a crash nobody wrote down when the meeting ended, but the tracks say how long it was.
    public func addMissingEnd() throws {
        guard let info, info.end == nil else { return }
        let bytes = Track.allCases.compactMap { (try? FileManager.default.attributesOfItem(atPath: recording($0).path))?[.size] as? Int }.max() ?? 0
        let recorded = max(Double(bytes / 2) / Double(SpeechEngine.sampleRate), (transcript?.turns ?? liveTurns).map(\.end).max() ?? 0)
        try update { $0.end = $0.start.addingTimeInterval(recorded + ($0.pauses ?? []).reduce(0) { $0 + $1.seconds }) }
    }

    /// Adds guesses for speakers who have neither a name nor a guess yet, and returns the transcript as it is now.
    func add(guesses: [Speaker]) throws -> Transcript? {
        try Self.changes.withLock { _ in
            guard var transcript else { return nil }
            for index in transcript.speakers.indices where transcript.speakers[index].name == nil && transcript.speakers[index].guess == nil {
                transcript.speakers[index].guess = guesses.first { $0.id == transcript.speakers[index].id }?.guess
            }
            try save(transcript)
            return transcript
        }
    }

    /// Adds a summary that was written from `basis`. Names and a title that the user gave in the meantime win.
    func add(_ summary: Summary, writtenFrom basis: Transcript) throws {
        try Self.changes.withLock { _ in
            let now = transcript ?? basis
            var summary = summary
            for speaker in basis.speakers {
                guard let current = now.speakers.first(where: { $0.id == speaker.id }) else { continue }
                let old = Summarizer.plainName(speaker), new = Summarizer.plainName(current)
                if old != new { summary = summary.replacing(old, with: new) }
            }
            try add(summary, transcript: now)
            if var info, info.title.isEmpty {
                info.title = summary.title
                try save(info)
            }
        }
    }

    /// Gives a speaker a name, everywhere in this meeting and for the voices of later ones.
    public func rename(_ speaker: Int, to name: String, library: URL = Folders.library) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try Self.changes.withLock { _ in
            guard var transcript, let index = transcript.speakers.firstIndex(where: { $0.id == speaker }), !name.isEmpty else { return }
            let old = Summarizer.plainName(transcript.speakers[index])
            transcript.speakers[index].name = name
            transcript.speakers[index].guess = nil
            try save(transcript)
            if let summary {
                if old == name { try saveSummaryText(summary, transcript: transcript) }
                else { try add(summary.replacing(old, with: name), transcript: transcript) }
            }
            if let print = voicePrints[speaker] {
                var book = try VoiceBook.load(from: library)
                book.learn(name, print: print)
                try book.save(to: library)
            }
        }
    }

    // MARK: Corrections

    /// What was heard, before the first correction.
    private static let original = "transcript.original.json"
    public var isTranscriptEdited: Bool { FileManager.default.fileExists(atPath: file(Self.original).path) }

    /// Changes one line of the transcript, or takes it out without a text.
    public func edit(turn id: Int, text: String?) throws {
        try Self.changes.withLock { _ in
            guard var transcript, let index = transcript.turns.firstIndex(where: { $0.id == id }) else { return }
            if !isTranscriptEdited { try write(transcript, to: Self.original) }
            let old = transcript.turns[index]
            let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if text.isEmpty { transcript.turns.remove(at: index) }
            else { transcript.turns[index] = Turn(id: old.id, speaker: old.speaker, start: old.start, end: old.end, text: text) }
            try save(transcript)
        }
    }

    /// Brings back every line as it was heard. Names stay.
    public func restoreTranscript() throws {
        try Self.changes.withLock { _ in
            guard var original: Transcript = read(Self.original) else { return }
            if let transcript { original.speakers = transcript.speakers }
            try save(original)
            try FileManager.default.removeItem(at: file(Self.original))
        }
    }

    // MARK: Pictures

    public struct Picture: Sendable, Identifiable, Hashable {
        public let file: URL
        /// Seconds since the start, for a picture that was taken during the meeting.
        public let time: TimeInterval?
        public var id: URL { file }
    }

    private var pictureFolder: URL { folder.appending(path: "Pictures", directoryHint: .isDirectory) }

    /// In the order they were taken; the others after them.
    public var pictures: [Picture] {
        let files = (try? FileManager.default.contentsOfDirectory(at: pictureFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.map { file in
            let match = file.lastPathComponent.prefixMatch(of: /Picture (\d+)-(\d\d)-(\d\d)/)
            let time = match.flatMap { match in
                Int(match.1).flatMap { hours in Int(match.2).flatMap { minutes in Int(match.3).map { TimeInterval(hours * 3600 + minutes * 60 + $0) } } }
            }
            return Picture(file: URL(filePath: file.path), time: time)
        }
        .sorted { ($0.time ?? .infinity, $0.file.lastPathComponent) < ($1.time ?? .infinity, $1.file.lastPathComponent) }
    }

    /// `ending` is the type of the file, for example "png".
    public func add(picture data: Data, ending: String, at time: TimeInterval) throws {
        let seconds = Int(max(0, time))
        let name = String(format: "Picture %d-%02d-%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        try FileManager.default.createDirectory(at: pictureFolder, withIntermediateDirectories: true)
        try data.write(to: ProjectStore.free(pictureFolder.appending(path: "\(name).\(ending)")), options: .atomic)
    }

    /// Copies a picture the user already has.
    public func add(picture file: URL) throws {
        try FileManager.default.createDirectory(at: pictureFolder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: ProjectStore.free(pictureFolder.appending(path: file.lastPathComponent)))
    }

    /// Writes `summary.md` again, for example after a speaker got a name.
    public func saveSummaryText(_ summary: Summary, transcript: Transcript) throws {
        try Data(summary.markdown(transcript).utf8).write(to: file("summary.md"), options: .atomic)
    }

    /// Bare 16 kHz samples. They exist only until the final transcript and `audio.m4a` are safe.
    public func recording(_ track: Track) -> URL { file("\(track.rawValue).pcm") }
    public var audio: URL { file("audio.m4a") }
    /// True after the recording and also after a crash: the sound is there, the final transcript is not.
    public var needsTranscript: Bool {
        transcript == nil && Track.allCases.contains { FileManager.default.fileExists(atPath: recording($0).path) }
    }

    public var isUnfinished: Bool {
        needsTranscript || (summary == nil && transcript.map { !$0.turns.isEmpty } ?? false)
    }

    /// The best there is to copy: the summary, otherwise the notes and what was said.
    public var text: RichText {
        let title = info?.title ?? "", transcript = transcript ?? Transcript(speakers: [], turns: liveTurns)
        if let summary { return summary.text(transcript, title: title) }
        return RichText((title.isEmpty ? [] : [.title(title)]) + (notes.isEmpty ? [] : [.paragraph(notes)]) + transcript.text.blocks)
    }

    /// Title, notes, transcript and summary in one searchable text.
    public var searchText: String {
        let spoken = transcript?.turns ?? liveTurns
        return [info?.title ?? "", notes, summary.map { $0.markdown(transcript ?? .empty) } ?? ""]
            .joined(separator: "\n") + "\n" + spoken.map(\.text).joined(separator: "\n")
    }
}
