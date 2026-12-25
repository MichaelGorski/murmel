import Foundation

/// Something in the library that can belong to a project. Written as readable text, for example "meeting/2026-12-25 23-20".
public enum LibraryItem: Hashable, Sendable, Codable {
    /// The name of its folder.
    case meeting(String)
    case dictation(Date)
    /// The name of its file.
    case note(String)

    public init?(_ text: String) {
        let parts = text.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "meeting": self = .meeting(parts[1])
        case "dictation":
            guard let date = try? Date(parts[1], strategy: .iso8601) else { return nil }
            self = .dictation(date)
        case "note": self = .note(parts[1])
        default: return nil
        }
    }

    public var text: String {
        switch self {
        case .meeting(let name): "meeting/\(name)"
        case .dictation(let date): "dictation/\(date.formatted(.iso8601))"
        case .note(let name): "note/\(name)"
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let item = Self(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown entry")
        }
        self = item
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// A folder in `Projects`: `project.json` lists what belongs to it, and the files the user put there lie beside it.
public struct Project: Sendable, Identifiable, Equatable {
    public enum Color: String, Codable, Sendable, CaseIterable { case blue, teal, green, yellow, orange, red, pink, purple }

    struct Info: Codable {
        let id: UUID
        var color: Color
        /// Entries that a later version may add are kept as text and never lost.
        var items: [String]
    }

    public let folder: URL
    public let id: UUID
    public let color: Color
    public let items: [LibraryItem]

    public var name: String { folder.lastPathComponent }
}

/// All projects of the library.
public struct ProjectStore: Sendable {
    public enum Failure: Error, LocalizedError {
        case unreadable(String)
        public var errorDescription: String? {
            switch self { case .unreadable(let name): "The project “\(name)” cannot be read. Its file project.json is damaged." }
        }
    }

    public let folder: URL

    public init(library: URL = Folders.library) {
        folder = library.appending(path: "Projects", directoryHint: .isDirectory)
    }

    /// In the order of their names.
    public func all() -> [Project] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { try? project(in: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @discardableResult public func create(_ name: String) throws -> Project {
        let used = Set(all().map(\.color))
        let color = Project.Color.allCases.first { !used.contains($0) } ?? .blue
        let folder = Self.free(folder.appending(path: Self.fileName(name, or: "New Project"), directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try save(.init(id: UUID(), color: color, items: []), in: folder)
        return try project(in: folder)
    }

    public func rename(_ project: Project, to name: String) throws {
        let name = Self.fileName(name, or: project.name)
        guard name != project.name else { return }
        let target = folder.appending(path: name, directoryHint: .isDirectory)
        // Only the case changes: for macOS this is the same folder.
        let isSame = name.localizedCaseInsensitiveCompare(project.name) == .orderedSame
        try FileManager.default.moveItem(at: project.folder, to: isSame ? target : Self.free(target))
    }

    public func set(_ color: Project.Color, for project: Project) throws {
        try change(project) { $0.color = color }
    }

    /// Puts entries into a project and takes them out of every other one. Without a project they belong to none.
    public func move(_ items: [LibraryItem], to target: Project?) throws {
        let texts = items.map(\.text)
        // First in, then out, so that an error in between never loses an entry.
        if let target {
            try change(target) { info in info.items += texts.filter { !info.items.contains($0) } }
        }
        for project in all() where project.id != target?.id && project.items.contains(where: items.contains) {
            try change(project) { $0.items.removeAll(where: texts.contains) }
        }
    }

    // MARK: Files

    /// Everything the user put into the project, newest first.
    public func files(of project: Project) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: project.folder, includingPropertiesForKeys: [.addedToDirectoryDateKey], options: .skipsHiddenFiles)) ?? []
        func added(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate) ?? .distantPast }
        return files.filter { $0.lastPathComponent != Self.info }.map { ($0, added($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// Copies a file into the project. A file of another project moves instead.
    @discardableResult public func add(_ file: URL, to project: Project) throws -> URL {
        let home = file.deletingLastPathComponent().standardizedFileURL.path
        if home == project.folder.standardizedFileURL.path { return file }
        let target = Self.free(project.folder.appending(path: file.lastPathComponent))
        if home.hasPrefix(folder.standardizedFileURL.path + "/") { try FileManager.default.moveItem(at: file, to: target) }
        else { try FileManager.default.copyItem(at: file, to: target) }
        return target
    }

    /// Saves something that has no file yet, for example a picture from a web page.
    @discardableResult public func add(_ data: Data, named name: String, to project: Project) throws -> URL {
        let target = Self.free(project.folder.appending(path: Self.fileName(name, or: "File")))
        try data.write(to: target, options: .atomic)
        return target
    }

    // MARK: Helpers

    private static let info = "project.json"

    private func info(in folder: URL) throws -> Project.Info {
        do { return try JSON.decoder.decode(Project.Info.self, from: Data(contentsOf: folder.appending(path: Self.info))) }
        catch { throw Failure.unreadable(folder.lastPathComponent) }
    }

    private func project(in folder: URL) throws -> Project {
        let info = try info(in: folder)
        return Project(
            folder: URL(filePath: folder.path, directoryHint: .isDirectory), id: info.id, color: info.color,
            items: info.items.compactMap(LibraryItem.init))
    }

    private func save(_ info: Project.Info, in folder: URL) throws {
        try JSON.file.encode(info).write(to: folder.appending(path: Self.info), options: .atomic)
    }

    private func change(_ project: Project, _ change: (inout Project.Info) -> Void) throws {
        var info = try info(in: project.folder)
        change(&info)
        try save(info, in: project.folder)
    }

    /// Without the signs a file name cannot have.
    static func fileName(_ text: String, or fallback: String) -> String {
        let name = text.replacing(/[\/:\\\n\r\t]+/, with: "-").trimmingCharacters(in: .whitespaces.union(["."]))
        return name.isEmpty ? fallback : String(name.prefix(80))
    }

    /// The same place, or the next one with a number that is still free.
    static func free(_ url: URL) -> URL {
        let folder = url.deletingLastPathComponent(), ending = url.pathExtension
        // The dot in "Release 2.0" does not start a file type.
        let hasEnding = !url.hasDirectoryPath && !ending.isEmpty
        let base = hasEnding ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        var result = url, number = 2
        while FileManager.default.fileExists(atPath: result.path) {
            result = folder.appending(path: "\(base) \(number)" + (hasEnding ? ".\(ending)" : ""), directoryHint: url.hasDirectoryPath ? .isDirectory : .notDirectory)
            number += 1
        }
        return result
    }
}
