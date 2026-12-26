import AppKit

/// One note: a document that TextEdit opens too, with its pictures inside.
public struct Note: Sendable, Identifiable, Hashable {
    public let file: URL
    public let created: Date
    /// The first line.
    public let title: String
    /// The lines below the title, in one.
    public let preview: String
    /// Everything, for the search.
    public let text: String
    public let isPinned: Bool

    /// The name of its file, which is also how a project knows it.
    public var id: String { file.deletingPathExtension().lastPathComponent }
}

/// All notes: `Notes/<date>.rtfd`. Earlier versions lie in the hidden folder `Notes/.versions`.
public struct NoteStore: Sendable {
    public struct Version: Sendable, Identifiable, Hashable {
        public let file: URL
        public let date: Date
        public var id: URL { file }
    }

    public let folder: URL
    /// Saves within this time belong to one version.
    private static let pause: TimeInterval = 600
    private static let versionLimit = 50
    private static let name = Date.VerbatimFormatStyle(
        format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))-\(minute: .twoDigits)-\(second: .twoDigits)",
        timeZone: .current, calendar: Calendar(identifier: .gregorian))

    public init(library: URL = Folders.library) { folder = library.appending(path: "Notes", directoryHint: .isDirectory) }

    /// The pinned ones first, then the newest first.
    public func all() -> [Note] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let pinned = pinned()
        return files.filter { $0.pathExtension == "rtfd" }.map { note($0, pinned: pinned) }
            .sorted { ($0.isPinned ? 1 : 0, $0.created, $0.id) > ($1.isPinned ? 1 : 0, $1.created, $1.id) }
    }

    public func note(_ id: String) -> Note? {
        let file = folder.appending(path: "\(id).rtfd")
        return FileManager.default.fileExists(atPath: file.path) ? note(file, pinned: pinned()) : nil
    }

    private func note(_ file: URL, pinned: Set<String>) -> Note {
        let text = ((try? Self.read(file).string) ?? "").replacing("\u{FFFC}", with: "")
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let id = file.deletingPathExtension().lastPathComponent
        // A number behind the date tells two notes of one second apart. A file from elsewhere may have any name.
        let created = (try? Date(String(id.prefix(19)), strategy: Self.name.parseStrategy))
            ?? (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        return Note(
            file: URL(filePath: file.path), created: created, title: String((lines.first ?? "").prefix(120)),
            preview: String(Self.preview(lines.dropFirst()).prefix(400)), text: text, isPinned: pinned.contains(id))
    }

    /// Without the signs of lists, which mean nothing in one line. Their points are set apart instead.
    private static func preview(_ lines: some Sequence<String>) -> String {
        lines.reduce("") { result, line in
            let isPoint = line.first.map { "•☐☑".contains($0) } ?? false
            let text = isPoint ? line.dropFirst().trimmingCharacters(in: .whitespaces) : line
            return result.isEmpty || text.isEmpty ? result + text : result + (isPoint ? " · " : " ") + text
        }
    }

    @discardableResult public func create(now: Date = .now) throws -> Note {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = ProjectStore.free(folder.appending(path: "\(now.formatted(Self.name)).rtfd"))
        try Self.write(NSAttributedString(), to: file)
        return note(file, pinned: [])
    }

    public func content(of note: Note) throws -> NSAttributedString { try Self.read(note.file) }
    public func content(of version: Version) throws -> NSAttributedString { try Self.read(version.file) }

    /// Keeps what was there before, at most once in ten minutes, or always with `keepsOld`.
    public func save(_ content: NSAttributedString, to note: Note, keepsOld: Bool = false, now: Date = .now) throws {
        try keepVersion(of: note, now: now, always: keepsOld)
        try Self.write(content, to: note.file)
    }

    public func restore(_ version: Version, of note: Note, now: Date = .now) throws {
        let content = try content(of: version)
        try keepVersion(of: note, now: now, always: true)
        try Self.write(content, to: note.file)
    }

    // MARK: Versions

    private func versionFolder(_ note: Note) -> URL { folder.appending(path: ".versions/\(note.id)", directoryHint: .isDirectory) }

    /// Newest first.
    public func versions(of note: Note) -> [Version] {
        let files = (try? FileManager.default.contentsOfDirectory(at: versionFolder(note), includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            TimeInterval(file.deletingPathExtension().lastPathComponent).map { Version(file: file, date: Date(timeIntervalSince1970: $0)) }
        }.sorted { $0.date > $1.date }
    }

    private func keepVersion(of note: Note, now: Date, always: Bool) throws {
        let versions = versions(of: note)
        if !always, let last = versions.first, now.timeIntervalSince(last.date) < Self.pause { return }
        guard let old = try? Self.read(note.file), old.length > 0 else { return }
        try FileManager.default.createDirectory(at: versionFolder(note), withIntermediateDirectories: true)
        // Two versions of one second lie a second apart.
        var second = Int(now.timeIntervalSince1970)
        var target: URL { versionFolder(note).appending(path: "\(second).rtfd") }
        while FileManager.default.fileExists(atPath: target.path) { second += 1 }
        try FileManager.default.copyItem(at: note.file, to: target)
        for version in versions.dropFirst(Self.versionLimit - 1) { try? FileManager.default.removeItem(at: version.file) }
    }

    // MARK: Pins

    private var pins: ListStore<String> { ListStore("pinned.json", folder: folder) }
    private func pinned() -> Set<String> { Set((try? pins.all()) ?? []) }

    public func pin(_ note: Note, _ isPinned: Bool) throws {
        var all = pinned()
        if isPinned { all.insert(note.id) } else { all.remove(note.id) }
        try pins.save(all.sorted())
    }

    // MARK: Files

    private static func read(_ file: URL) throws -> NSAttributedString {
        try NSAttributedString(url: file, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
    }

    private static func write(_ content: NSAttributedString, to file: URL) throws {
        let wrapper = try content.fileWrapper(
            from: NSRange(location: 0, length: content.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        try wrapper.write(to: file, options: .atomic, originalContentsURL: nil)
    }
}
