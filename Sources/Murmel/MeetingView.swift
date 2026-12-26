import MurmelCore
import QuickLook
import SwiftUI

/// One meeting: summary, own notes and pictures in front, the conversation beside them.
struct MeetingView: View {
    let model: AppModel
    let meeting: Meeting

    enum Part { case summary, notes, pictures }

    @State private var info = MeetingInfo(title: "", start: .now)
    @State private var title = ""
    @State private var notes = ""
    @State private var savedNotes = ""
    @State private var transcript: Transcript?
    @State private var liveTurns: [Turn] = []
    @State private var summary: Summary?
    @State private var versions: [Int] = []
    /// An older version the user looks at; nil for the newest.
    @State private var version: Int?
    @State private var pictures: [Meeting.Picture] = []
    @State private var part = Part.notes
    @State private var isLoaded = false
    @State private var isTargeted = false
    @AppStorage("showsConversation") private var showsConversation = true
    @FocusState private var isWriting: Bool
    /// A new window selects its first text field, and the next key would replace the title. So the field comes later.
    @State private var canEditTitle = false

    private var meetings: MeetingController { model.meetings }
    private var recording: MeetingController.Recording? { meetings.recording?.meeting == meeting ? meetings.recording : nil }
    private var isWorking: Bool { meetings.working[meeting.folder] != nil }
    private var place: Asker.Place { .init(name: meeting.folder.lastPathComponent, entries: [.meeting(meeting.folder.lastPathComponent)]) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header
                tabs
                front
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottom) {
                if transcript != nil {
                    AskBar(model: model, place: place, prompt: "Ask about this meeting") { turn in
                        showsConversation = true
                        model.target = turn
                    }
                }
            }
            if showsConversation {
                Theme.line.frame(width: 1)
                ConversationView(
                    model: model, meeting: meeting, info: info, transcript: transcript, turns: recording?.turns ?? transcript?.turns ?? liveTurns,
                    pauses: recording?.pauses ?? info.pauses ?? [], isRecording: recording != nil
                )
                .frame(width: 330).transition(.move(edge: .trailing))
            }
        }
        .takesDrops(isTargeted: $isTargeted) { dropped in
            meetings.add(pictures: dropped, to: meeting)
            part = .pictures
        }
        .overlay { if isTargeted { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.accent, lineWidth: 3).allowsHitTesting(false) } }
        .task(id: meetings.changes[meeting.folder, default: 0]) { load() }
        .task(id: notes) {
            // Saves a moment after the last key press.
            guard isLoaded, notes != savedNotes else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { saveNotes() }
        }
        .task(id: title) {
            guard isLoaded, title != info.title else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { saveTitle() }
        }
        .onAppear {
            if model.target != nil { showsConversation = true }
            Task {
                isWriting = recording != nil
                try? await Task.sleep(for: .milliseconds(300))
                canEditTitle = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .saveNow)) { _ in save() }
        .onDisappear(perform: save)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button("Back", systemImage: "chevron.left") { meetings.selection = nil }.labelStyle(.iconOnly).buttonStyle(.quiet).font(.system(size: 14, weight: .medium)).help("Back")
                    .padding(.leading, -8)
                Group {
                    if canEditTitle {
                        TextField(info.displayTitle, text: $title).textFieldStyle(.plain).onSubmit(saveTitle).accessibilityLabel("Title")
                    } else {
                        Text(info.displayTitle).lineLimit(1)
                    }
                }
                .font(Theme.title)
                Spacer(minLength: 8)
                CopyButton(title: "Copy Everything") { meeting.text }.buttonStyle(.softRound).disabled(transcript == nil && notes.isEmpty)
                Menu("More", systemImage: "ellipsis") { menu }.menuStyle(.button).menuIndicator(.hidden).labelStyle(.iconOnly).buttonStyle(.softRound).fixedSize()
                Button("Conversation", systemImage: "sidebar.trailing") { withAnimation(.snappy(duration: 0.22)) { showsConversation.toggle() } }
                    .labelStyle(.iconOnly).buttonStyle(.softRound).help("Show or hide the conversation")
            }
            HStack(spacing: 8) {
                Text(subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                if let project = model.projects.project(of: .meeting(meeting.folder.lastPathComponent)) {
                    Button { model.show(.project(project.id)) } label: {
                        HStack(spacing: 5) {
                            Circle().fill(project.color.color).frame(width: 7, height: 7)
                            Text(project.name)
                        }
                        .font(.system(size: 11.5)).padding(.horizontal, 8).frame(height: 21).background(Theme.soft, in: .capsule)
                    }
                    .buttonStyle(.plain).help("Open the project")
                }
            }
            if let recording { RecordingBar(model: model, recording: recording) { part = .pictures }.padding(.top, 8) }
            if let step = meetings.working[meeting.folder] { WorkingBar(step: step).padding(.top, 8) }
            if let warning = info.warning { ProblemLabel(text: warning) }
            if let problem = info.failure ?? meetings.problems[meeting.folder] {
                ProblemLabel(text: problem)
                if recording == nil, !isWorking { Button("Try Again") { meetings.finishWork(on: meeting) }.buttonStyle(.soft) }
            }
        }
        .padding(EdgeInsets(top: 28, leading: 32, bottom: 8, trailing: 24))
    }

    private var subtitle: String {
        [info.start.formatted(date: .long, time: .shortened), info.seconds.map(MeetingInfo.length), info.app ?? info.source].compactMap(\.self).joined(separator: " · ")
    }

    @ViewBuilder private var menu: some View {
        ProjectMenu(projects: model.projects, item: .meeting(meeting.folder.lastPathComponent))
        Divider()
        Menu("Summarize Again", systemImage: "arrow.clockwise") {
            Button("In the Language That Was Spoken") { summarize(nil) }
            Button("In German") { summarize("German") }
            Button("In English") { summarize("English") }
        }
        .disabled(transcript == nil || isWorking || recording != nil)
        if meeting.isTranscriptEdited { Button("Restore the Conversation as Heard", systemImage: "arrow.uturn.backward") { meetings.restoreTranscript(of: meeting) } }
        Button("Copy Question About Recording", systemImage: "square.on.square") { Consent.copy() }
        Divider()
        Button("Show in Finder", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([meeting.folder]) }
        Button("Move to Trash", systemImage: "trash", role: .destructive) { meetings.moveToTrash(meeting) }.disabled(recording != nil || isWorking)
    }

    private func summarize(_ language: String?) {
        saveNotes()
        version = nil
        meetings.summarizeAgain(meeting, language: language)
    }

    // MARK: Front

    private var tabs: some View {
        HStack(spacing: 8) {
            Tabs(selection: $part, items: (summary == nil ? [] : [(.summary, "Summary")]) + [(.notes, "My Notes"), (.pictures, pictures.isEmpty ? "Pictures" : "Pictures (\(pictures.count))")])
            switch part {
            case .summary:
                if versions.count > 1 { versionMenu }
                if let shown { CopyButton(title: "Copy Summary", showsTitle: true) { shown.text(transcript ?? .empty, title: title) }.buttonStyle(.quiet).font(.system(size: 12.5)) }
            case .notes:
                if !notes.isEmpty { CopyButton(title: "Copy Notes", showsTitle: true) { RichText(notes) }.buttonStyle(.quiet).font(.system(size: 12.5)) }
            case .pictures: EmptyView()
            }
        }
        .padding(EdgeInsets(top: 0, leading: 32, bottom: 0, trailing: 24))
    }

    private var versionMenu: some View {
        Menu(version.map { "Version \($0)" } ?? "Newest Version") {
            ForEach(versions.reversed(), id: \.self) { number in
                Button(number == versions.last ? "Newest Version" : "Version \(number)") { version = number == versions.last ? nil : number }
            }
        }
        .menuStyle(.button).buttonStyle(.quiet).font(.system(size: 12.5)).fixedSize()
    }

    /// The version the user looks at.
    private var shown: Summary? { version.flatMap(meeting.summary(version:)) ?? summary }

    @ViewBuilder private var front: some View {
        switch part {
        case .summary:
            if let shown {
                VStack(alignment: .leading, spacing: 0) {
                    if version != nil {
                        HStack {
                            Text("This is an earlier version.").foregroundStyle(.secondary)
                            Button("Use This One") {
                                meetings.save(shown, in: meeting)
                                version = nil
                            }
                            .buttonStyle(.soft)
                        }
                        .font(Theme.body).padding(EdgeInsets(top: 14, leading: 32, bottom: 0, trailing: 24))
                    }
                    SummaryView(summary: shown, transcript: transcript, change: version == nil ? { meetings.save($0, in: meeting) } : nil) {
                        showsConversation = true
                        model.target = $0
                    }
                }
            }
        case .notes: NotesField(text: $notes).focused($isWriting)
        case .pictures: PictureGrid(meetings: meetings, meeting: meeting, pictures: pictures)
        }
    }

    // MARK: Files

    private func load() {
        // Never overwrites what is being typed.
        let typesTitle = isLoaded && title != info.title
        info = meeting.info ?? info
        if !typesTitle { title = info.title }
        if !isLoaded {
            notes = meeting.notes
            savedNotes = notes
        }
        let hadSummary = summary != nil
        versions = meeting.summaryVersions
        summary = meeting.summary
        transcript = meeting.transcript
        pictures = meeting.pictures
        if transcript == nil { liveTurns = meeting.liveTurns }
        // Never takes the field away from somebody who is writing.
        if summary != nil, !hadSummary, !isWriting { part = .summary }
        isLoaded = true
    }

    private func save() {
        saveNotes()
        saveTitle()
    }

    private func saveNotes() {
        guard isLoaded, notes != savedNotes else { return }
        do {
            try meeting.save(notes: notes)
            savedNotes = notes
        } catch { meetings.problem = error.localizedDescription }
    }

    private func saveTitle() {
        guard isLoaded, title != info.title else { return }
        do {
            try meeting.update { $0.title = title }
            info.title = title
            meetings.changed(meeting)
        } catch { meetings.problem = error.localizedDescription }
    }
}

// MARK: Parts of the header

private struct ProblemLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.system(size: 12.5)).foregroundStyle(Theme.orange).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
    }
}

private struct RecordingBar: View {
    let model: AppModel
    let recording: MeetingController.Recording
    let onPicture: () -> Void

    var body: some View {
        TimelineView(.periodic(from: recording.start, by: 1)) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Circle().fill(recording.isPaused ? Theme.orange : Theme.red).frame(width: 9, height: 9)
                    RecordingTime(recording: recording).font(.system(size: 14, weight: .medium))
                    if recording.isPaused { Text("Paused").font(.system(size: 12.5)).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Picture of a Window", systemImage: "camera.viewfinder") { take(choosing: false) }.labelStyle(.iconOnly).buttonStyle(.softRound)
                        .help(model.screen.hasChoice ? "Take another picture of the same window" : "Take a picture of a window")
                        .contextMenu { Button("Choose Another Window…") { take(choosing: true) } }
                    Button(recording.isPaused ? "Resume" : "Pause", systemImage: recording.isPaused ? "play.fill" : "pause.fill") { model.meetings.togglePause() }.buttonStyle(.soft)
                    Button("Finish", systemImage: "stop.fill") { model.meetings.stop() }.buttonStyle(.ink)
                }
                .padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 8)).background(Theme.soft, in: .rect(cornerRadius: 12))
                if !recording.hearsOthers, recording.app != nil, !recording.isPaused, recording.seconds(at: context.date) > 20 {
                    HStack {
                        Text("No sound from the others yet. Murmel may need the permission “System Audio Recording”.")
                        Button("Open Settings", action: Permission.openSystemAudioSettings).buttonStyle(.plain).foregroundStyle(Theme.accent)
                    }
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func take(choosing: Bool) {
        let meeting = recording.meeting
        Task {
            do {
                guard let picture = try await model.screen.take(choosing: choosing) else { return }
                model.meetings.add(pictures: [.picture(picture, .png)], to: meeting)
                onPicture()
            } catch { model.meetings.problem = error.localizedDescription }
        }
    }
}

private struct WorkingBar: View {
    let step: MeetingProcessor.Step

    var body: some View {
        HStack(spacing: 10) {
            switch step {
            case .voices: Text("Telling the voices apart…")
            case .transcript(let share):
                Text("Writing the conversation…")
                ProgressView(value: share).frame(width: 140)
            case .sound: Text("Saving the sound…")
            case .summary: Text("Writing the summary…")
            }
            if case .transcript = step {} else { ProgressView().controlSize(.small) }
        }
        .font(.system(size: 12.5)).foregroundStyle(.secondary)
    }
}

// MARK: Notes and pictures

private struct NotesField: View {
    @Binding var text: String

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 15)).lineSpacing(5).scrollContentBackground(.hidden)
            .contentMargins(.bottom, 80, for: .scrollContent)
            .padding(EdgeInsets(top: 16, leading: 27, bottom: 0, trailing: 20))  // the editor adds 5 points itself
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Write down what matters to you. The summary pays special attention to it.")
                        .font(.system(size: 15)).foregroundStyle(.tertiary).padding(EdgeInsets(top: 16, leading: 32, bottom: 0, trailing: 20)).allowsHitTesting(false)
                }
            }
    }
}

private struct PictureGrid: View {
    let meetings: MeetingController
    let meeting: Meeting
    let pictures: [Meeting.Picture]
    @State private var preview: URL?
    @State private var picksFiles = false

    var body: some View {
        ScrollView {
            if pictures.isEmpty {
                EmptyNote(title: "No pictures yet", symbol: "photo.on.rectangle", text: "Drop screenshots here, or take a picture of a window while the meeting is recorded.") {
                    Button("Add Pictures…") { picksFiles = true }.buttonStyle(.soft)
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 14)], alignment: .leading, spacing: 14) {
                    ForEach(pictures) { picture in
                        FileTile(file: picture.file, label: picture.time.map { RecordingTime.text($0) }, isSelected: preview == picture.file) { preview = picture.file }
                            .contextMenu {
                                Button("Open", systemImage: "arrow.up.forward") { NSWorkspace.shared.open(picture.file) }
                                Button("Copy", systemImage: "square.on.square") {
                                    guard let image = NSImage(contentsOf: picture.file) else { return }
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.writeObjects([image])
                                }
                                Button("Show in Finder", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([picture.file]) }
                                Divider()
                                Button("Move to Trash", systemImage: "trash", role: .destructive) { meetings.remove(picture, from: meeting) }
                            }
                    }
                }
                Button("Add Pictures…", systemImage: "plus") { picksFiles = true }.buttonStyle(.soft).padding(.top, 14).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .contentMargins(.bottom, 80, for: .scrollContent)
        .padding(EdgeInsets(top: 18, leading: 32, bottom: 0, trailing: 24))
        .quickLookPreview($preview, in: pictures.map(\.file))
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let files): meetings.add(pictures: files.map(Dropped.file), to: meeting)
            case .failure(let error): meetings.problem = error.localizedDescription
            }
        }
    }
}

// MARK: Summary

struct SummaryView: View {
    let summary: Summary
    let transcript: Transcript?
    /// Saves a corrected summary; nil while an earlier version is shown.
    var change: ((Summary) -> Void)?
    /// Shows the place in the conversation.
    let show: (Int) -> Void
    @State private var editsOverview = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    if editsOverview, let change {
                        TextCorrection(text: summary.overview) { text in
                            editsOverview = false
                            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
                            var new = summary
                            new.overview = text
                            new.doubtful = nil
                            change(new)
                        }
                    } else {
                        Text(summary.overview).lineSpacing(5).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            .copyable(edit: change == nil ? nil : { editsOverview = true }) { RichText(summary.overview) }
                    }
                    if let doubtful = summary.doubtful { DoubtLabel(facts: doubtful, place: "in the conversation") }
                    if let transcript, !transcript.unconfirmed.isEmpty {
                        Text("Not confirmed yet: \(transcript.unconfirmed.formatted()). Click a name in the conversation to confirm it.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                }
                let sections = summary.sections(transcript ?? .empty)
                ForEach(sections.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 9) {
                        Text(sections[index].title).font(.system(size: 15, weight: .semibold)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            .copyable("Copy Section") { sections[index].text }.accessibilityAddTraits(.isHeader)
                        ForEach(sections[index].items.indices, id: \.self) { item in
                            PointView(item: sections[index].items[item], transcript: transcript, show: show, change: change.map { change in
                                { text in
                                    var new = summary
                                    new.setText(text, section: sections[index].id, item: item)
                                    change(new)
                                }
                            })
                        }
                    }
                }
            }
            .font(.system(size: 14))
            .padding(EdgeInsets(top: 20, leading: 32, bottom: 90, trailing: 24))
            .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct DoubtLabel: View {
    let facts: [String]
    let place: String

    var body: some View {
        Label("Please check \(facts.formatted()): not said \(place) in this form.", systemImage: "questionmark.circle").font(.system(size: 11.5)).foregroundStyle(Theme.orange)
    }
}

private struct PointView: View {
    let item: Summary.Section.Item
    let transcript: Transcript?
    let show: (Int) -> Void
    /// Takes the corrected text; an empty one removes the point.
    let change: ((String) -> Void)?
    @State private var isEditing = false

    private var text: Text {
        let person = item.person.isEmpty ? Text("") : Text("\(Text(item.person).bold())  ")
        let due = item.due.isEmpty ? Text("") : Text("  \(item.due)").foregroundStyle(.secondary)
        return Text("\(person)\(item.point.text)\(due)")
    }

    var body: some View {
        if isEditing, let change {
            TextCorrection(text: item.point.text) { text in
                isEditing = false
                if let text { change(text) }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Circle().fill(Theme.accent.opacity(0.7)).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                VStack(alignment: .leading, spacing: 3) {
                    text.lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let doubtful = item.point.doubtful { DoubtLabel(facts: doubtful, place: "at this place") }
                }
                Spacer(minLength: 12)
                if let turn = transcript?.turns.first(where: { $0.id == item.point.turns.first }) {
                    Button(turn.clock) { show(turn.id) }.buttonStyle(.plain).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).help("Show in the conversation")
                }
            }
            // Alone, a point is a sentence and not a list.
            .copyable(edit: change == nil ? nil : { isEditing = true }, remove: change.map { change in { change("") } }) {
                RichText([item.person.isEmpty ? .paragraph(item.point.text) : .paragraph(lead: item.person, item.point.text)])
            }
        }
    }
}
