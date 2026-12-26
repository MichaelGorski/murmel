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
    private var owners: [EntryID: Project.ID] = [:] { didSet { if owners != oldValue { revision += 1 } } }
    /// Counts the changes of what belongs where.
    private(set) var revision = 0
    @ObservationIgnored private var reported: Set<String> = []
    @ObservationIgnored private let store: ProjectStore

    init(library: URL = Folders.library) {
        store = ProjectStore(library: library)
        load()
    }

    /// Also after a visit to the Finder, where somebody may have changed the folders.
    func load() {
        all = store.all()
        files = Dictionary(all.map { ($0.id, store.files(of: $0)) }, uniquingKeysWith: { first, _ in first })
        owners = Dictionary(all.flatMap { project in project.items.map { ($0, project.id) } }, uniquingKeysWith: { first, _ in first })
        for name in store.damaged() where reported.insert(name).inserted {
            problem = ProjectStore.Failure.unreadable(name).localizedDescription
        }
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
        if dropped.isEmpty { problem = "Murmel can keep files and pictures. What you dropped is neither." }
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
    /// Told apart with every kind of colour vision, in light and dark, because a chart uses them side by side.
    var color: Color {
        switch self {
        case .blue: Theme.color(0x257DE0, 0x338CED)
        case .teal: Theme.color(0x00B894, 0x00A888)
        case .green: Theme.color(0x008A17, 0x0AAC23)
        case .yellow: Theme.color(0xF2A600, 0xD28E05)
        case .orange: Theme.color(0xF47230, 0xE76624)
        case .red: Theme.color(0xEC4647, 0xEB6263)
        case .pink: Theme.color(0xEE7FAC, 0xE24D8B)
        case .purple: Theme.color(0x6A4CE2, 0x9887EF)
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
enum Dropped: Sendable {
    case entry(DraggedEntry)
    case file(URL)
    case picture(Data, UTType)

    /// Reads the drag itself, because SwiftUI hands over only the address of a picture from a web page.
    static func read(_ pasteboard: NSPasteboard) -> [Dropped] {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { return files.map(Dropped.file) }
        return (pasteboard.pasteboardItems ?? []).compactMap { item in
            let types = item.types.compactMap { UTType($0.rawValue) }.filter { $0.conforms(to: .image) }
            // A browser also offers its own large TIFF copy of a small JPEG.
            guard let type = types.first(where: { $0 != .tiff }) ?? types.first, let data = item.data(forType: .init(type.identifier)) else { return nil }
            return .picture(data, type)
        }
    }
}

/// The view that something is dropped on.
private struct DropTarget: ViewModifier {
    @Binding var isTargeted: Bool
    let action: ([Dropped]) -> Void

    @MainActor static var pasteboard: () -> NSPasteboard = { NSPasteboard(name: .drag) }

    func body(content: Content) -> some View {
        content.onDrop(of: [.murmelEntry, .fileURL, .url, .image, .audio, .movie], isTargeted: $isTargeted) { providers in
            let entries = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.murmelEntry.identifier) }
            for entry in entries {
                _ = entry.loadTransferable(type: DraggedEntry.self) { result in
                    Task { @MainActor in action((try? result.get()).map { [.entry($0)] } ?? []) }
                }
            }
            if !entries.isEmpty { return true }
            let pasteboard = Self.pasteboard(), dropped = Dropped.read(pasteboard)
            if dropped.isEmpty { receivePromises(from: pasteboard) } else { action(dropped) }
            return true
        }
    }

    /// Some apps write the file only now, for example the preview of a new screenshot in the corner of the screen.
    private func receivePromises(from pasteboard: NSPasteboard) {
        let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        guard !promises.isEmpty else { return action([]) }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, operationQueue: .main) { file, error in
                MainActor.assumeIsolated {
                    action(error == nil ? [.file(file)] : [])
                    // An import reads the file only in a moment.
                    Task {
                        try? await Task.sleep(for: .seconds(600))
                        try? FileManager.default.removeItem(at: file)
                    }
                }
            }
        }
    }
}

extension View {
    /// Takes whatever a project can hold. `isTargeted` is true while something hovers over this view.
    func takesDrops(isTargeted: Binding<Bool>, _ action: @escaping ([Dropped]) -> Void) -> some View {
        modifier(DropTarget(isTargeted: isTargeted, action: action))
    }
}

/// For tests, which must not touch the drag of somebody who is working at this Mac.
@MainActor func readDrops(from pasteboard: @escaping () -> NSPasteboard) { DropTarget.pasteboard = pasteboard }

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
