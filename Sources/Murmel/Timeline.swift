import MurmelCore
import SwiftUI

/// One thing in the library, whatever kind it is.
enum LibraryEntry: Identifiable, Sendable {
    case meeting(MeetingController.Entry)
    case dictation(Dictation)
    case note(Note)

    enum Kind: CaseIterable { case dictation, meeting, note }

    var id: EntryID {
        switch self {
        case .meeting(let entry): .meeting(entry.meeting.folder.lastPathComponent)
        case .dictation(let dictation): .dictation(dictation.date)
        case .note(let note): .note(note.id)
        }
    }

    var kind: Kind {
        switch self {
        case .meeting: .meeting
        case .dictation: .dictation
        case .note: .note
        }
    }

    var date: Date {
        switch self {
        case .meeting(let entry): entry.info.start
        case .dictation(let dictation): dictation.date
        case .note(let note): note.created
        }
    }

    func matches(_ search: String) -> Bool {
        switch self {
        case .meeting(let entry): entry.searchText.localizedStandardContains(search)
        case .dictation(let dictation): dictation.text.localizedStandardContains(search) || dictation.raw.localizedStandardContains(search)
        case .note(let note): note.text.localizedStandardContains(search)
        }
    }

    /// What a question can be answered from.
    var excerpts: [Ask.Excerpt] {
        switch self {
        case .meeting(let entry): Ask.excerpts(of: entry.meeting)
        case .dictation(let dictation): Ask.excerpts(of: dictation.text, id: id, title: dictation.app.map { "Dictation in \($0)" } ?? "Dictation", date: date)
        case .note(let note): Ask.excerpts(of: note.text, id: id, title: note.title.isEmpty ? "Note" : note.title, date: date)
        }
    }
}

struct Day: Identifiable {
    let id: Date
    var entries: [LibraryEntry]

    /// Both newest first.
    static func group(_ entries: [LibraryEntry]) -> [Day] {
        let calendar = Calendar.current
        var days: [Day] = []
        for entry in entries.sorted(by: { $0.date > $1.date }) {
            if let last = days.last, last.id <= entry.date { days[days.count - 1].entries.append(entry) }
            else { days.append(Day(id: calendar.startOfDay(for: entry.date), entries: [entry])) }
        }
        return days
    }

    func title(now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(id, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(id, inSameDayAs: yesterday) { return "Yesterday" }
        let isThisYear = calendar.isDate(id, equalTo: now, toGranularity: .year)
        return id.formatted(isThisYear ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.weekday(.wide).day().month(.wide).year())
    }
}

/// Entries by day, one card per day.
struct DayList: View {
    let model: AppModel
    let days: [Day]
    /// Not on the page of a project, where it would say the same in every row.
    var showsProject = true
    /// The row under the pointer, for a preview beside the list.
    var onHover: (LibraryEntry) -> Void = { _ in }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(days) { day in
                Text(day.title()).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(EdgeInsets(top: 16, leading: 2, bottom: 0, trailing: 0))
                    .accessibilityAddTraits(.isHeader)
                LazyVStack(spacing: 0) {
                    ForEach(day.entries) { entry in
                        if entry.id != day.entries.first?.id { Theme.line.frame(height: 1).padding(.leading, 78) }
                        EntryRow(model: model, entry: entry, showsProject: showsProject).onHover { if $0 { onHover(entry) } }
                    }
                }
                .card()
                .clipShape(.rect(cornerRadius: 14))
            }
        }
    }
}

struct EntryRow: View {
    let model: AppModel
    let entry: LibraryEntry
    let showsProject: Bool
    @State private var isHovered = false
    @FocusState private var isFocused: Bool
    @State private var isExpanded = false
    @State private var showsOriginal = false
    @State private var isEditing = false
    /// Words Murmel learned from the last correction in this row.
    @State private var learned: [WordEntry] = []

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(entry.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                if !isEditing { actions.opacity(isHovered || isFocused || isPlaying ? 1 : 0) }
                if showsProject {
                    let project = model.projects.project(of: entry.id)
                    // Always takes its place, so that the buttons of all rows stand below each other.
                    Circle().fill(project?.color.color ?? .clear).frame(width: 8, height: 8).padding(.leading, 6)
                        .help(project?.name ?? "").accessibilityLabel(project.map { "Project \($0.name)" } ?? "").accessibilityHidden(project == nil)
                }
            }
        }
        .padding(EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 12))
        .background(Theme.ink.opacity(isHovered ? 0.03 : 0))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { if !isEditing { open() } }
        .focusable(!isEditing, interactions: .activate)
        .focused($isFocused)
        .focusEffectDisabled()
        .overlay { if isFocused { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1.5).padding(2).allowsHitTesting(false) } }
        .onKeyPress(keys: [.return, .space]) { _ in
            guard !isEditing else { return .ignored }
            open()
            return .handled
        }
        .onCopyCommand { [NSItemProvider(object: text.plain as NSString)] }
        .contextMenu { menu }
        .draggable(DraggedEntry(item: entry.id, text: text.plain)) {
            Label(title, systemImage: symbol).lineLimit(1).padding(8).frame(maxWidth: 260).card()
        }
        .accessibilityElement(children: isEditing || !learned.isEmpty ? .contain : .combine)
        .accessibilityAddTraits(isEditing ? [] : .isButton)
        .accessibilityAction(.default, open)
    }

    private var isPlaying: Bool { if case .dictation(let dictation) = entry { model.history.playing == dictation.date } else { false } }

    @ViewBuilder private var actions: some View {
        if case .dictation(let dictation) = entry, model.history.sounds.contains(dictation.date) {
            Button(isPlaying ? "Stop" : "Play", systemImage: isPlaying ? "stop.fill" : "play") { model.history.toggle(dictation.date) }
                .labelStyle(.iconOnly).buttonStyle(.quiet).help(isPlaying ? "Stop" : "Play the recording")
        }
        if !text.plain.isEmpty { CopyButton { text }.buttonStyle(.quiet) }
        Menu("More", systemImage: "ellipsis") { menu }
            .menuStyle(.button).buttonStyle(.quiet).menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize()
    }

    @ViewBuilder private var content: some View {
        switch entry {
        case .dictation(let dictation): dictationContent(dictation)
        case .meeting(let meeting):
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Image(systemName: symbol).foregroundStyle(Theme.accent).imageScale(.small).accessibilityLabel("Meeting")
                    Text(title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    if model.meetings.recording?.meeting == meeting.meeting {
                        Text("Recording").font(.caption.weight(.medium)).foregroundStyle(Theme.red)
                    } else if model.meetings.working[meeting.id] != nil {
                        ProgressView().controlSize(.mini).accessibilityLabel("Working")
                    } else if meeting.info.failure != nil {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.orange).accessibilityLabel("Not finished")
                    }
                }
                if let overview = meeting.overview { Text(overview).font(Theme.body).foregroundStyle(.secondary).lineSpacing(2).lineLimit(2) }
                if !meeting.details.isEmpty { Text(meeting.details).font(.system(size: 11.5)).foregroundStyle(.tertiary) }
            }
        case .note(let note):
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Image(systemName: symbol).foregroundStyle(Theme.accent).imageScale(.small).accessibilityLabel("Note")
                    Text(title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    if note.isPinned { Image(systemName: "pin.fill").imageScale(.small).foregroundStyle(.tertiary).accessibilityLabel("Pinned") }
                }
                if !note.preview.isEmpty { Text(note.preview).font(Theme.body).foregroundStyle(.secondary).lineSpacing(2).lineLimit(2) }
            }
        }
    }

    @ViewBuilder private func dictationContent(_ dictation: Dictation) -> some View {
        if model.history.retrying.contains(dictation.date) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Writing again…").font(Theme.body).foregroundStyle(.secondary)
            }
        } else if let state = dictation.state {
            HStack(spacing: 10) {
                Text(state == .cancelled ? "Cancelled" : "Not written").font(Theme.body).foregroundStyle(.secondary)
                if let seconds = dictation.seconds { Text(RecordingTime.text(max(1, seconds))).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.tertiary) }
                Button(state == .cancelled ? "Recover" : "Try Again") { Task { await model.history.retry(dictation) } }
                    .buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accent)
            }
        } else if isEditing {
            TextCorrection(text: dictation.text) { text in
                isEditing = false
                if let text { learned = model.correct(dictation, to: text) }
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(showsOriginal ? dictation.raw : dictation.text)
                    .font(Theme.body).foregroundStyle(showsOriginal ? .secondary : .primary)
                    .lineSpacing(3).lineLimit(isExpanded ? nil : 3)
                if !learned.isEmpty {
                    HStack(spacing: 8) {
                        Text("Learned: \(learned.map(\.word).formatted())").foregroundStyle(.secondary)
                        Button("Undo") {
                            model.language.remove(learned)
                            learned = []
                        }
                        .buttonStyle(.plain).foregroundStyle(Theme.accent)
                    }
                    .font(.system(size: 12))
                }
            }
        }
    }

    private var symbol: String {
        switch entry {
        case .meeting: "person.wave.2"
        case .dictation: "waveform"
        case .note: "note.text"
        }
    }

    private var title: String {
        switch entry {
        case .meeting(let meeting): meeting.info.displayTitle
        case .dictation(let dictation): dictation.text
        case .note(let note): note.title.isEmpty ? "New note" : note.title
        }
    }

    private var text: RichText {
        switch entry {
        case .dictation(let dictation): RichText(showsOriginal ? dictation.raw : dictation.text)
        case .meeting(let entry): entry.meeting.text
        case .note(let note): RichText(note.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func open() {
        switch entry {
        case .meeting(let meeting): model.meetings.selection = meeting.id
        case .dictation: withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
        case .note(let note): model.openedNote = note.id
        }
    }

    @ViewBuilder private var menu: some View {
        if !text.plain.isEmpty { Button("Copy", systemImage: "square.on.square") { text.copy() } }
        ProjectMenu(projects: model.projects, item: entry.id)
        switch entry {
        case .dictation(let dictation):
            let hasSound = model.history.sounds.contains(dictation.date)
            Divider()
            if dictation.state == nil {
                Button("Correct…", systemImage: "pencil") { isEditing = true }
                if dictation.raw != dictation.text {
                    Button(showsOriginal ? "Show Final Text" : "Show What Was Heard", systemImage: showsOriginal ? "text.quote" : "ear") { showsOriginal.toggle() }
                }
                Button("New Note with This Text", systemImage: "note.text.badge.plus") { if let note = model.notes.create(with: dictation.text) { model.openedNote = note.id } }
            }
            if hasSound {
                Button(dictation.state == nil ? "Write Again" : "Try Again", systemImage: "arrow.clockwise") { Task { await model.history.retry(dictation) } }
                Button("Show Recording in Finder", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([model.history.file(dictation.date)]) }
            }
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) { askToDelete(dictation) }
            if let app = dictation.app { Divider(); Text("Dictated in \(app)") }
        case .meeting(let entry):
            Button("Open", systemImage: "arrow.up.forward") { open() }
            Button("Show in Finder", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([entry.meeting.folder]) }
            Divider()
            Button("Move to Trash", systemImage: "trash", role: .destructive) { model.meetings.moveToTrash(entry.meeting) }
                .disabled(model.meetings.recording?.meeting == entry.meeting || model.meetings.working[entry.id] != nil)
        case .note(let note): NoteActions(model: model, note: note)
        }
    }

    /// Unlike everything else, a dictation does not go to the Trash: its line is gone from the file.
    private func askToDelete(_ dictation: Dictation) {
        let alert = NSAlert()
        alert.messageText = "Delete this dictation?"
        alert.informativeText = "Its text and its recording are removed for good."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { model.delete(dictation) }
    }
}

/// Changes a text in place. Return saves, Esc leaves it as it was.
struct TextCorrection: View {
    @State var text: String
    let done: (String?) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Text", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(Theme.body).lineSpacing(3).focused($isFocused)
                .padding(8)
                .background(Theme.page, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent.opacity(0.7)) }
                .onSubmit { done(text) }
                .onExitCommand { done(nil) }
            HStack(spacing: 6) {
                Button("Save") { done(text) }.buttonStyle(.ink)
                Button("Cancel") { done(nil) }.buttonStyle(.soft)
            }
        }
        .onAppear { isFocused = true }
    }
}

extension MeetingController.Entry {
    /// Length and app.
    var details: String { [info.seconds.map(MeetingInfo.length), info.app ?? info.source].compactMap(\.self).joined(separator: " · ") }
}

extension MeetingInfo {
    var displayTitle: String { title.isEmpty ? "Meeting at \(start.formatted(date: .omitted, time: .shortened))" : title }

    static func length(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
