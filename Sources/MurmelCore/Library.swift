import Foundation

/// The folders Murmel uses. In the sandbox the usual folder lookups point into the app's container, so these start
/// at the real home folder; the entitlements allow exactly these two places.
public enum Folders {
    public static let home = URL(filePath: String(cString: getpwuid(getuid()).pointee.pw_dir), directoryHint: .isDirectory)
    /// Read only for the app. Filled by scripts/fetch-models.sh.
    public static let models = home.appending(path: "Library/Application Support/Murmel/Models", directoryHint: .isDirectory)
    /// Models that the user added. In the sandbox this is inside the container of the app.
    public static let customModels = URL.applicationSupportDirectory.appending(path: "Murmel/Custom Models", directoryHint: .isDirectory)
    /// Everything the user said, as plain files.
    public static let library = home.appending(path: "Documents/Murmel", directoryHint: .isDirectory)
}

/// One dictation. `raw` is what was heard, `text` what was inserted.
public struct Dictation: Codable, Sendable, Identifiable, Equatable {
    /// Why there is no text. The sound can still become one.
    public enum State: String, Codable, Sendable { case cancelled, failed }

    public var id: Date { date }
    public let date: Date
    public var app: String?
    /// The bundle identifier of the app.
    public var bundle: String?
    public var raw: String
    public var text: String
    /// How long the user spoke.
    public var seconds: Double?
    /// How many words Murmel changed.
    public var edits: Int?
    public var state: State?
    /// `raw` is what the user asked for, and `text` is what the model wrote.
    public var isCommand: Bool?

    public init(
        date: Date, app: String?, bundle: String? = nil, raw: String, text: String, seconds: Double? = nil, edits: Int? = nil, state: State? = nil, isCommand: Bool? = nil
    ) {
        // The file keeps whole seconds, and the date is also what a project knows a dictation by.
        self.date = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
        self.app = app
        self.bundle = bundle
        self.raw = raw
        self.text = text
        self.seconds = seconds
        self.edits = edits
        self.state = state
        self.isCommand = isCommand
    }

    /// How many words the user spoke.
    public var wordCount: Int { (isCommand == true ? raw : text).split(whereSeparator: \.isWhitespace).count }
}

/// All dictations, one JSON object per line. A later line for the same moment replaces the earlier one.
public struct DictationLog: Sendable {
    private let file: URL

    public init(folder: URL = Folders.library) {
        file = folder.appending(path: "dictations.jsonl")
    }

    public func add(_ dictation: Dictation) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSON.add(dictation, to: file)
    }

    /// Newest first. A damaged line, for example after a power cut, is skipped.
    public func all() throws -> [Dictation] {
        var found: [Date: Dictation] = [:]
        for line in try lines() {
            if let dictation = Self.read(line) { found[dictation.date] = dictation }
        }
        return found.values.sorted { $0.date > $1.date }
    }

    /// Takes every line of this dictation out of the file. All other lines stay exactly as they are.
    public func remove(_ date: Date) throws {
        let kept = try lines().filter { Self.read($0)?.date != date }
        try Data(kept.joined(separator: Data("\n".utf8)) + (kept.isEmpty ? Data() : Data("\n".utf8))).write(to: file, options: .atomic)
    }

    public func removeAll() throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    private func lines() throws -> [Data] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file) else { throw UnreadableFile(file) }
        return data.split(separator: UInt8(ascii: "\n"))
    }
    private static func read(_ line: Data) -> Dictation? { try? JSON.decoder.decode(Dictation.self, from: line) }
}

/// The sound of the last dictations, so that they can be played, written again and recovered.
public struct DictationSounds: Sendable {
    private let folder: URL
    /// In UTC, so that a journey to another time zone does not separate a sound from its text.
    private static let name = Date.ISO8601FormatStyle(timeSeparator: .omitted, timeZone: .gmt)

    public init(folder: URL = Folders.library) {
        self.folder = folder.appending(path: "Dictations", directoryHint: .isDirectory)
    }

    public func file(_ date: Date) -> URL { folder.appending(path: "\(date.formatted(Self.name)).m4a") }

    public func save(_ samples: [Float], for date: Date) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try SoundFile.write([WaveFile.pcm(samples)], to: file(date), bitRate: 32_000)
    }

    public func samples(for date: Date) throws -> [Float] { try SoundFile.samples(file(date)) }

    /// The moments that have a sound.
    public func all() -> Set<Date> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(files.filter { $0.hasSuffix(".m4a") }.compactMap { try? Date(String($0.dropLast(4)), strategy: Self.name) })
    }

    public func remove(_ date: Date) throws {
        if FileManager.default.fileExists(atPath: file(date).path) { try FileManager.default.removeItem(at: file(date)) }
    }
}

/// There is a file, but it cannot be read: a typing mistake, or iCloud has it and there is no connection. It is never
/// replaced, because nobody has seen what is in it.
public struct UnreadableFile: LocalizedError {
    let name: String
    init(_ file: URL) { name = file.lastPathComponent }
    public var errorDescription: String? {
        "The file “\(name)” in Documents/Murmel cannot be read. Murmel leaves it as it is and saves nothing there until it is corrected or moved away."
    }
}

enum JSON {
    /// Nil when there is no file.
    static func load<Value: Decodable>(_ type: Value.Type, from file: URL) throws -> Value? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        do { return try decoder.decode(type, from: Data(contentsOf: file)) } catch { throw UnreadableFile(file) }
    }

    /// Replaces only a file that can be read as `type`.
    static func save<Value: Decodable>(_ value: some Encodable, over type: Value.Type, to file: URL) throws {
        _ = try load(type, from: file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try self.file.encode(value).write(to: file, options: .atomic)
    }

    /// Adds one line. If the last one was cut off, for example by a full disk, the new one still starts on its own line.
    static func add(_ value: some Encodable, to file: URL) throws {
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        var data = try line.encode(value) + Data("\n".utf8)
        if try handle.seekToEnd() > 0 {
            try handle.seek(toOffset: handle.offsetInFile - 1)
            if try handle.read(upToCount: 1) != Data("\n".utf8) { data = Data("\n".utf8) + data }
        }
        try handle.write(contentsOf: data)
    }

    static let line: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
    static let file: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
