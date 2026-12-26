import MurmelCore
import SwiftUI

/// All notes on the left, the open one on the right.
struct NotesPage: View {
    @Bindable var model: AppModel
    @State private var search = ""

    var body: some View {
        let shown = search.isEmpty ? model.notes.all : model.notes.all.filter { $0.text.localizedStandardContains(search) }
        // Without a choice, the first one is open.
        let open = model.openedNote.flatMap { model.notes[$0] } ?? shown.first
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("Notes").font(Theme.title).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Write a Note", systemImage: "square.and.pencil", action: write).labelStyle(.iconOnly).buttonStyle(.softRound).help("Write a note")
                    Button("Speak a Note", systemImage: "mic.fill", action: speak).labelStyle(.iconOnly).buttonStyle(.ink).help("Speak a note").disabled(model.bar.isRecording)
                }
                .padding(.horizontal, 6)
                SearchField(text: $search).padding(.horizontal, 6)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(shown) { note in NoteRow(model: model, note: note, isOpen: note.id == open?.id) { model.openedNote = note.id } }
                    }
                }
            }
            .padding(EdgeInsets(top: 30, leading: 14, bottom: 14, trailing: 10))
            .frame(width: 268)
            Theme.line.frame(width: 1)
            if let open, model.notes.inWindows.contains(open.id) {
                EmptyNote(title: "Open in its own window", symbol: "macwindow.on.rectangle", text: "Close the window to go on here.") {
                    Button("Show Window") { model.openWindow(for: open) }.buttonStyle(.ink)
                }
                .frame(maxHeight: .infinity)
            } else if let open {
                NoteView(model: model, note: open).id(open.id)
            } else {
                EmptyNote(title: search.isEmpty ? "No notes yet" : "Nothing found", symbol: "note.text", text: search.isEmpty ? "Speak, and Murmel writes it down. You can go on by hand or with your voice at any time." : "") {
                    if search.isEmpty {
                        Button("Speak a Note", systemImage: "mic.fill", action: speak).buttonStyle(.ink).disabled(model.bar.isRecording)
                        Button("Write", action: write).buttonStyle(.soft)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func write() {
        search = ""
        if let note = model.notes.create() { model.openedNote = note.id }
    }
    private func speak() {
        search = ""
        guard let note = model.notes.create() else { return }
        model.openedNote = note.id
        model.dictation.speak(into: note.id)
    }
}

private struct NoteRow: View {
    let model: AppModel
    let note: Note
    let isOpen: Bool
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(note.title.isEmpty ? "New note" : note.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if note.isPinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.accent).accessibilityLabel("Pinned") }
                    if let project = model.projects.project(of: .note(note.id)) { Circle().fill(project.color.color).frame(width: 7, height: 7).help(project.name) }
                }
                Text("\(note.created.formatted(.dateTime.day().month())) \(note.preview)").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.ink.opacity(isOpen ? 0.08 : isHovered ? 0.04 : 0), in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }
        .contextMenu {
            ProjectMenu(projects: model.projects, item: .note(note.id))
            NoteActions(model: model, note: note)
        }
        .draggable(DraggedEntry(item: .note(note.id), text: note.text))
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// The menu of a note, wherever it is shown.
struct NoteActions: View {
    let model: AppModel
    let note: Note

    var body: some View {
        Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") { model.notes.pin(note) }
        Button("Open in Own Window", systemImage: "macwindow.on.rectangle") { model.openWindow(for: note) }
        Button("Show in Finder", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([note.file]) }
        Divider()
        Button("Move to Trash", systemImage: "trash", role: .destructive) { model.delete(note) }
    }
}

/// One note with its tools. Used on the page and in the floating window.
struct NoteView: View {
    let model: AppModel
    let note: Note
    var isFloating = false
    @State private var editor = NoteEditorModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if isFloating { Spacer().frame(width: 62) }
                ForEach(NoteEditorModel.Format.allCases, id: \.self) { format in
                    Button(format.name, systemImage: format.symbol) { editor.apply(format) }
                        .background(Theme.accent.opacity(editor.active.contains(format) ? 0.16 : 0), in: .rect(cornerRadius: 7))
                        .help(format.name)
                }
                Button("Picture…", systemImage: "photo") { editor.addPicture() }.help("Add a picture")
                Spacer()
                if !isFloating {
                    Button("Own Window", systemImage: "macwindow.on.rectangle") { model.openWindow(for: note) }.help("Open in its own window, above all others")
                }
                Menu("Versions", systemImage: "clock.arrow.circlepath") { versions }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize().help("Earlier versions")
                CopyButton(title: "Copy the Note") { RichText(editor.plain) } copy: { editor.copyAll() }
                Menu("More", systemImage: "ellipsis") {
                    ProjectMenu(projects: model.projects, item: .note(note.id))
                    NoteActions(model: model, note: note)
                }
                .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            }
            .labelStyle(.iconOnly).buttonStyle(.quiet).font(.system(size: 13))
            .padding(.horizontal, 14).frame(height: 44)
            .background { if isFloating { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) } }
            NoteEditor(model: editor).padding(.horizontal, isFloating ? 6 : 24)
            speech.frame(maxWidth: .infinity).padding(.top, 8).padding(.bottom, 14)
            // The page has an alert for this.
            if isFloating, let problem = model.notes.problem {
                Text(problem).font(.system(size: 11.5)).foregroundStyle(Theme.orange).padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { editor.open(note, in: model.notes) }
        .onDisappear {
            editor.close()
            if isFloating { model.notes.inWindows.remove(note.id) }
            model.tidy(note.id)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in editor.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .saveNow)) { _ in editor.save() }
    }

    /// Speaking comes first, so it has the largest button.
    @ViewBuilder private var speech: some View {
        if model.bar.purpose == .note(note.id) {
            SpeakingControls(model: model).barShape().environment(\.colorScheme, .dark)
        } else if model.dictation.written.contains(note.id) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Writing").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }
            .frame(height: 42)
        } else {
            Button("Speak", systemImage: "mic.fill") { model.dictation.speak(into: note.id) }
                .buttonStyle(.ink).frame(height: 42).help("Speak into this note").disabled(model.bar.isRecording)
        }
    }

    @ViewBuilder private var versions: some View {
        let versions = model.notes.store.versions(of: note)
        if versions.isEmpty { Text("No earlier versions yet") }
        ForEach(versions.prefix(20)) { version in
            Button(version.date.formatted(date: .abbreviated, time: .shortened)) {
                editor.save()
                model.notes.restore(version, of: note)
                editor.open(note, in: model.notes)
            }
        }
    }
}

/// A small window above all others.
struct NoteWindow: View {
    let model: AppModel
    let id: Note.ID?

    var body: some View {
        Group {
            if let note = id.flatMap({ model.notes[$0] }) { NoteView(model: model, note: note, isFloating: true) }
            else { EmptyNote(title: "This note is gone", symbol: "note.text", text: "") }
        }
        .frame(minWidth: 320, minHeight: 240)
        .background(Theme.page).foregroundStyle(Theme.ink).tint(Theme.accent)
        .ignoresSafeArea()
    }
}
