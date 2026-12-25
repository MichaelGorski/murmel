import Foundation

/// The folders Murmel uses. In the sandbox the usual folder lookups point into the app's container, so these start
/// at the real home folder; the entitlements allow exactly these two places.
public enum Folders {
    public static let home = URL(filePath: String(cString: getpwuid(getuid()).pointee.pw_dir), directoryHint: .isDirectory)
    /// Read only for the app. Filled by scripts/fetch-models.sh.
    public static let models = home.appending(path: "Library/Application Support/Murmel/Models", directoryHint: .isDirectory)
    /// Everything the user said, as plain files.
    public static let library = home.appending(path: "Documents/Murmel", directoryHint: .isDirectory)
}

/// One dictation. `raw` is what was heard, `text` what was inserted.
public struct Dictation: Codable, Sendable, Identifiable, Equatable {
    public var id: Date { date }
    public let date: Date
    public let app: String?
    public let raw: String
    public let text: String

    public init(date: Date, app: String?, raw: String, text: String) {
        // The file keeps whole seconds, and the date is also what a project knows a dictation by.
        self.date = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
        self.app = app
        self.raw = raw
        self.text = text
    }
}

/// All dictations, one JSON object per line. Lines are only ever added.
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
    public func all() -> [Dictation] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return data.split(separator: UInt8(ascii: "\n")).reversed().compactMap { try? JSON.decoder.decode(Dictation.self, from: $0) }
    }
}

/// The user's own spellings, one per line in a text file that any editor can open.
public struct WordList: Sendable {
    public let file: URL

    public init(folder: URL = Folders.library) {
        file = folder.appending(path: "dictionary.txt")
    }

    public func words() -> [String] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    public func createIfMissing() throws {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# Names and terms Murmel should spell exactly like this, one per line.\n".utf8).write(to: file)
    }
}

enum JSON {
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
