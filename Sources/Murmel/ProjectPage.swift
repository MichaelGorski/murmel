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
                    ContentUnavailableView {
                        Label("Nothing here yet", systemImage: "square.and.arrow.down")
                    } description: {
                        Text("Drag meetings and dictations onto the project in the sidebar. Screenshots, sound files and other documents can come from the Finder.")
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                }
                if !files.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 180), spacing: 14)], alignment: .leading, spacing: 14) {
                        ForEach(files, id: \.self) { file in
                            FileTile(file: file, isSelected: preview == file) { preview = file }
                                .contextMenu { menu(for: file) }
                        }
                    }
                }
                DayList(model: model, days: Day.group(entries), showsProject: false)
            }
            .pageWidth()
        }
        .quickLookPreview($preview, in: files)
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let picked): model.projects.add(picked, to: project)
            case .failure(let error): model.projects.problem = error.localizedDescription
            }
        }
        .dropDestination(for: Dropped.self) { dropped, _ in
            model.projects.drop(dropped, on: project)
            return true
        } isTargeted: { isTargeted = $0 }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 14).strokeBorder(project.color.color, lineWidth: 3).padding(8).allowsHitTesting(false)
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
            Button("Add Files…", systemImage: "plus") { picksFiles = true }
            Menu("More", systemImage: "ellipsis") { ProjectActions(model: model, project: project) }
                .menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize()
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
        alert.informativeText = "Its meetings and dictations stay in Murmel."
            + (count > 0 ? " \(count == 1 ? "The file" : "The \(count) files") in it will be in the Trash too." : "")
        alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if model.page == .project(project.id) { model.show(.home) }
        model.projects.moveToTrash(project)
    }
}

private struct FileTile: View {
    let file: URL
    let isSelected: Bool
    let open: () -> Void
    @State private var picture: NSImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                ZStack {
                    if let picture { Image(nsImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 4)) }
                    else { Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data)).resizable().scaledToFit().padding(16) }
                }
                .frame(height: 92).frame(maxWidth: .infinity)
                Text(file.lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle)
            }
            .padding(10)
            .card()
        }
        .buttonStyle(.plain)
        .draggable(file)
        .help(file.lastPathComponent)
        .task(id: file) {
            let request = QLThumbnailGenerator.Request(
                fileAt: file, size: CGSize(width: 180, height: 92), scale: scale, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}
