import MurmelCore
import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The files of a project and everything that was said for it.
struct ProjectPage: View {
    let model: AppModel
    let project: Project
    @State private var name = ""
    @State private var preview: URL?
    @State private var isTargeted = false
    @State private var picksFiles = false
    /// The field exists only while the name is being changed; otherwise the window would select it by itself.
    @State private var isNaming = false
    @FocusState private var isNameFocused: Bool

    private var files: [URL] { model.projects.files[project.id] ?? [] }

    var body: some View {
        let items = Set(project.items)
        let entries = model.entries.filter { items.contains($0.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if files.isEmpty, entries.isEmpty {
                    EmptyNote(
                        title: "Nothing here yet", symbol: "square.and.arrow.down",
                        text: "Drag meetings, dictations and notes onto the project in the sidebar. Screenshots, sound files and other documents can come from the Finder.")
                }
                if !files.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 12)], alignment: .leading, spacing: 12) {
                        ForEach(files, id: \.self) { file in
                            FileTile(file: file, isSelected: preview == file) { preview = file }
                                .contextMenu { menu(for: file) }
                        }
                    }
                }
                DayList(model: model, days: Day.group(entries), showsProject: false)
            }
            .pageWidth()
            .padding(.bottom, 56)
        }
        .overlay(alignment: .bottom) {
            if !entries.isEmpty { AskBar(model: model, place: .init(name: project.id.uuidString, entries: items), prompt: "Ask about \(project.name)") }
        }
        .quickLookPreview($preview, in: files)
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let picked): model.projects.add(picked, to: project)
            case .failure(let error): model.projects.problem = error.localizedDescription
            }
        }
        .takesDrops(isTargeted: $isTargeted) { model.projects.drop($0, on: project) }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 18).strokeBorder(project.color.color, lineWidth: 3).allowsHitTesting(false)
            }
        }
        .onAppear {
            name = project.name
            // A project that was just made wants its name.
            if model.namesProject == project.id {
                model.namesProject = nil
                isNaming = true
            }
        }
        .onChange(of: isNaming) { if !isNaming { rename() } }
        .onDisappear { if isNaming { rename() } }
        .onChange(of: project.name) { name = project.name }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").font(.title).foregroundStyle(project.color.color).accessibilityHidden(true)
            Group {
                if isNaming {
                    TextField("Name", text: $name)
                        .textFieldStyle(.plain).focused($isNameFocused)
                        .onSubmit { isNaming = false }
                        .onExitCommand {
                            name = project.name
                            isNaming = false
                        }
                        .onAppear { isNameFocused = true }
                        .onChange(of: isNameFocused) { if !isNameFocused { isNaming = false } }
                } else {
                    Button(project.name) { isNaming = true }.buttonStyle(.plain).lineLimit(1).help("Change the name")
                }
            }
            .font(Theme.title)
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu("More", systemImage: "ellipsis") { ProjectActions(model: model, project: project) }
                .menuStyle(.button).menuIndicator(.hidden).labelStyle(.iconOnly).buttonStyle(.softRound).fixedSize()
            Button("Add Files…") { picksFiles = true }.buttonStyle(.ink)
        }
    }

    private func rename() {
        guard name != project.name else { return }
        model.projects.rename(project, to: name)
        name = model.projects[project.id]?.name ?? name
    }

    @ViewBuilder private func menu(for file: URL) -> some View {
        Button("Open", systemImage: "arrow.up.forward") { NSWorkspace.shared.open(file) }
        Button("Show in Finder", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        Menu("Move to Project", systemImage: "folder") {
            ForEach(model.projects.all.filter { $0.id != project.id }) { other in
                Button(other.name) { model.projects.add([file], to: other) }
            }
        }
        .disabled(model.projects.all.count < 2)
        Divider()
        Button("Move to Trash", systemImage: "trash", role: .destructive) { model.projects.moveToTrash(file) }
    }
}

/// The menu of a project, in the sidebar and on its page.
struct ProjectActions: View {
    let model: AppModel
    let project: Project

    var body: some View {
        Picker("Color", selection: Binding(get: { project.color }, set: { model.projects.set($0, for: project) })) {
            ForEach(Project.Color.allCases, id: \.self) { Text($0.rawValue.capitalized) }
        }
        Button("Show in Finder", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([project.folder]) }
        Divider()
        Button("Move to Trash", systemImage: "trash", role: .destructive) { askToTrash() }
    }

    private func askToTrash() {
        let count = model.projects.files[project.id]?.count ?? 0
        let alert = NSAlert()
        alert.messageText = "Move the project “\(project.name)” to the Trash?"
        alert.informativeText = "Its meetings, dictations and notes stay in Murmel."
            + (count > 0 ? " \(count == 1 ? "The file" : "The \(count) files") in it will be in the Trash too." : "")
        alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if model.page == .project(project.id) { model.show(.home) }
        model.projects.moveToTrash(project)
    }
}

/// A file with its picture.
struct FileTile: View {
    let file: URL
    /// Instead of the name of the file.
    var label: String?
    let isSelected: Bool
    let open: () -> Void
    @State private var picture: NSImage?
    @State private var isHovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Button(action: open) {
            VStack(spacing: 7) {
                ZStack {
                    if let picture { Image(nsImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 4)) }
                    else { Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data)).resizable().scaledToFit().padding(16) }
                }
                .frame(height: 96).frame(maxWidth: .infinity)
                Text(label ?? file.lastPathComponent).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
            }
            .padding(10)
            .card()
            .overlay { if isHovered || isSelected { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.accent.opacity(isSelected ? 1 : 0.45), lineWidth: 1.5) } }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .draggable(file)
        .help(file.lastPathComponent)
        .task(id: file) {
            let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 260, height: 96), scale: scale, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}
