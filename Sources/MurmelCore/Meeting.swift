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
/// `summaries/1.json`, `2.json`, … (every version is kept), `summary.md` (the newest), `audio.m4a`.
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

    private var summaryNumbers: [Int] {
        ((try? FileManager.default.contentsOfDirectory(atPath: file("summaries").path)) ?? [])
            .compactMap { Int($0.replacing(".json", with: "")) }.sorted()
    }
    public var summary: Summary? { summaryNumbers.last.flatMap { read("summaries/\($0).json") } }
    /// Adds a version. Earlier ones stay.
    public func add(_ summary: Summary, transcript: Transcript) throws {
        try FileManager.default.createDirectory(at: file("summaries"), withIntermediateDirectories: true)
        try write(summary, to: "summaries/\((summaryNumbers.last ?? 0) + 1).json")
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
