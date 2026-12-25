import AppKit
import CoreTransferable
import MurmelCore
import SwiftUI
import UniformTypeIdentifiers
import os

/// The projects of the library and everything the user does with them.
@MainActor @Observable final class Projects {
    private(set) var all: [Project] = []
    /// The files of each project, newest first.
    private(set) var files: [Project.ID: [URL]] = [:]
    /// Shown once as an alert.
    var problem: String?
    private var owners: [EntryID: Project.ID] = [:]
    @ObservationIgnored private let store: ProjectStore

    init(library: URL = Folders.library) {
        store = ProjectStore(library: library)
        load()
    }

    /// Also after a visit to the Finder, where somebody may have changed the folders.
    func load() {
        all = store.all()
        files = Dictionary(uniqueKeysWithValues: all.map { ($0.id, store.files(of: $0)) })
        owners = Dictionary(all.flatMap { project in project.items.map { ($0, project.id) } }, uniquingKeysWith: { first, _ in first })
    }

    subscript(id: Project.ID) -> Project? { all.first { $0.id == id } }

    func project(of item: EntryID) -> Project? { owners[item].flatMap { self[$0] } }

    @discardableResult func create(_ name: String = "New Project") -> Project? {
        var project: Project?
        perform { project = try store.create(name) }
        return project
    }

    func rename(_ project: Project, to name: String) { perform { try store.rename(project, to: name) } }
    func set(_ color: Project.Color, for project: Project) { perform { try store.set(color, for: project) } }
    func move(_ items: [EntryID], to project: Project?) { perform { try store.move(items, to: project) } }

    func add(_ files: [URL], to project: Project) {
        perform {
            for file in files {
                let isScoped = file.startAccessingSecurityScopedResource()
                defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
                try store.add(file, to: project)
            }
        }
    }

    func drop(_ dropped: [Dropped], on project: Project) {
        move(dropped.compactMap { if case .entry(let entry) = $0 { entry.item } else { nil } }, to: project)
        add(dropped.compactMap { if case .file(let file) = $0 { file } else { nil } }, to: project)
        perform {
            for case .picture(let data, let type) in dropped {
                let time = Date.now.formatted(.verbatim(
                    "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))-\(minute: .twoDigits)-\(second: .twoDigits)",
                    timeZone: .current, calendar: .current))
                try store.add(data, named: "Picture \(time).\(type.preferredFilenameExtension ?? "png")", to: project)
            }
        }
    }

    /// The entries stay in the library; only the project and the files in it go to the Trash.
    func moveToTrash(_ project: Project) { recycle(project.folder) }
    func moveToTrash(_ file: URL) { recycle(file) }

    private func recycle(_ url: URL) {
        NSWorkspace.shared.recycle([url]) { _, error in
            Task { @MainActor in
                if let error { self.problem = error.localizedDescription }
                self.load()
            }
        }
    }

    private func perform(_ change: () throws -> Void) {
        do { try change() } catch {
            problem = error.localizedDescription
            Logger(subsystem: "Murmel", category: "projects").error("\(error.localizedDescription)")
        }
        load()
    }
}

extension Project.Color {
    var color: Color {
        switch self {
        case .blue: .blue
        case .teal: .teal
        case .green: .green
        case .yellow: .yellow
        case .orange: .orange
        case .red: .red
        case .pink: .pink
        case .purple: .purple
        }
    }
}

// MARK: Drag and drop

extension UTType {
    static let murmelEntry = UTType(exportedAs: "local.murmel.entry", conformingTo: .data)
}

/// An entry on its way to a project. Another app gets its text.
struct DraggedEntry: Codable, Transferable, Sendable {
    let item: EntryID
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .murmelEntry)
        ProxyRepresentation(exporting: \.text)
    }
}

/// What a project takes: entries of the library, files, and pictures without a file, for example from a web page.
enum Dropped: Transferable, Sendable {
    case entry(DraggedEntry)
    case file(URL)
    case picture(Data, UTType)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (entry: DraggedEntry) in Dropped.entry(entry) })
        ProxyRepresentation(importing: { (url: URL) in
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            return Dropped.file(url)
        })
        DataRepresentation(importedContentType: .png) { .picture($0, .png) }
        DataRepresentation(importedContentType: .jpeg) { .picture($0, .jpeg) }
        DataRepresentation(importedContentType: .tiff) { .picture($0, .tiff) }
    }
}

/// "Move to Project" in the menu of an entry.
struct ProjectMenu: View {
    let projects: Projects
    let item: EntryID

    var body: some View {
        let current = projects.project(of: item)
        Menu("Move to Project", systemImage: "folder") {
            ForEach(projects.all) { project in
                Toggle(project.name, isOn: Binding(get: { current?.id == project.id }, set: { projects.move([item], to: $0 ? project : nil) }))
            }
            if !projects.all.isEmpty { Divider() }
            Button("New Project") { if let project = projects.create() { projects.move([item], to: project) } }
            if let current { Button("Remove from “\(current.name)”") { projects.move([item], to: nil) } }
        }
    }
}
