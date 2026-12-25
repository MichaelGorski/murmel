import AVFoundation
import MurmelCore
import SwiftUI

/// One meeting: own notes and the summary in front, the conversation beside them.
struct MeetingView: View {
    let meetings: MeetingController
    let projects: Projects
    let meeting: Meeting

    enum Page: String, CaseIterable { case summary = "Summary", notes = "Notes" }

    @State private var info = MeetingInfo(title: "", start: .now)
    @State private var title = ""
    @State private var notes = ""
    @State private var savedNotes = ""
    @State private var transcript: Transcript?
    @State private var liveTurns: [Turn] = []
    @State private var summary: Summary?
    @State private var page = Page.notes
    @State private var isLoaded = false
    @State private var showsConversation = true
    /// The turn the summary points to.
    @State private var target: Int?
    @State private var player = Player()
    @FocusState private var isWriting: Bool
    /// A new window selects its first text field, and the next key would replace the title. So the field comes later.
    @State private var canEditTitle = false

    private var recording: MeetingController.Recording? {
        meetings.recording?.meeting == meeting ? meetings.recording : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            front
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .inspector(isPresented: $showsConversation) {
            conversation.inspectorColumnWidth(min: 260, ideal: 340, max: 560)
        }
        .toolbar { toolbar }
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
            Task {
                isWriting = recording != nil
                try? await Task.sleep(for: .milliseconds(300))
                canEditTitle = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .saveNow)) { _ in
            saveNotes()
            saveTitle()
        }
        .onDisappear {
            saveNotes()
            saveTitle()
            player.stop()
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if canEditTitle {
                    TextField(info.displayTitle, text: $title)
                        .textFieldStyle(.plain)
                        .onSubmit { saveTitle() }
                        .accessibilityLabel("Title")
                } else {
                    Text(info.displayTitle).lineLimit(1)
                }
            }
            .font(.title.weight(.semibold))
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
            if let recording { RecordingBar(recording: recording) { meetings.stop() }.padding(.top, 8) }
            if let step = meetings.working[meeting.folder] { WorkingBar(step: step).padding(.top, 8) }
            if let warning = info.warning { ProblemLabel(text: warning) }
            if let problem = info.failure ?? meetings.problems[meeting.folder] {
                ProblemLabel(text: problem)
                if recording == nil, meetings.working[meeting.folder] == nil {
                    Button("Try Again") { meetings.finishWork(on: meeting) }
                }
            }
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 12, trailing: 24))
    }

    private var subtitle: String {
        var parts = [info.start.formatted(date: .long, time: .shortened)]
        if let end = info.end {
            parts.append(MeetingInfo.length(end.timeIntervalSince(info.start)))
        }
        if let app = info.app { parts.append(app) }
        return parts.joined(separator: " · ")
    }

    // MARK: Notes and summary

    @ViewBuilder private var front: some View {
        HStack {
            if summary != nil {
                Picker("Show", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Spacer()
            if page == .summary, let summary {
                CopyButton(title: "Copy Summary", showsTitle: true) { summary.text(transcript ?? .empty, title: title) }
            } else if !notes.isEmpty {
                CopyButton(title: "Copy Notes", showsTitle: true) { RichText(notes) }
            }
        }
        .frame(maxWidth: SummaryView.width)
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        if page == .summary, let summary {
            SummaryView(summary: summary, transcript: transcript) {
                showsConversation = true
                target = $0
            }
        } else {
            NotesEditor(text: $notes).focused($isWriting)
        }
    }

    // MARK: Conversation

    @ViewBuilder private var conversation: some View {
        let turns = recording?.turns ?? transcript?.turns ?? liveTurns
        if turns.isEmpty {
            ContentUnavailableView(
                recording == nil ? "Nobody spoke" : "Listening…", systemImage: "waveform",
                description: Text(recording == nil ? "" : "What is said appears here after a short pause."))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(turns) { turn in
                            TurnView(
                                turn: turn, speaker: transcript?.speakers.first { $0.id == turn.speaker },
                                attendees: info.attendees, isTarget: target == turn.id,
                                isPlaying: player.isPlaying(turn),
                                play: FileManager.default.fileExists(atPath: meeting.audio.path) && transcript != nil
                                    ? { player.toggle(turn, in: meeting.audio) } : nil,
                                rename: transcript == nil ? nil : { meetings.rename(turn.speaker, in: meeting, to: $0) }
                            )
                            .id(turn.id)
                        }
                    }
                    .padding(20)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    HStack {
                        Text("Conversation").font(.headline)
                        Spacer()
                        CopyButton(title: "Copy Conversation", showsTitle: true) {
                            (transcript ?? Transcript(speakers: [], turns: turns)).text
                        }
                    }
                    .padding(EdgeInsets(top: 14, leading: 20, bottom: 4, trailing: 20))
                    .background(.bar)
                }
                .onChange(of: target) { _, target in
                    if let target { withAnimation { proxy.scrollTo(target, anchor: .center) } }
                }
                .onChange(of: recording?.turns.count) {
                    if let last = recording?.turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                ProjectMenu(projects: projects, item: .meeting(meeting.folder.lastPathComponent))
                Divider()
                Button("Summarize Again") {
                    saveNotes()
                    meetings.summarizeAgain(meeting)
                }
                .disabled(transcript == nil || meetings.working[meeting.folder] != nil)
                Button("Copy Question About Recording") { Consent.copy() }
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([meeting.folder]) }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Conversation", systemImage: "sidebar.trailing") { showsConversation.toggle() }
                .help("Show or hide the conversation")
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
        summary = meeting.summary
        transcript = meeting.transcript
        if transcript == nil { liveTurns = meeting.liveTurns }
        // Never takes the editor away from somebody who is writing.
        if summary != nil, !hadSummary, !isWriting { page = .summary }
        isLoaded = true
    }

    private func saveNotes() {
        guard isLoaded, notes != savedNotes else { return }
        do {
            try meeting.save(notes: notes)
            savedNotes = notes
        } catch { NSSound.beep() }
    }

    private func saveTitle() {
        guard isLoaded, title != info.title else { return }
        do {
            try meeting.update { $0.title = title }
            info.title = title
            meetings.changed(meeting)
        } catch { NSSound.beep() }
    }
}

private struct ProblemLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(.orange).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }
}

private struct RecordingBar: View {
    let recording: MeetingController.Recording
    let stop: () -> Void

    var body: some View {
        TimelineView(.periodic(from: recording.start, by: 1)) { context in
            let time = context.date.timeIntervalSince(recording.start)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Circle().fill(.red).frame(width: 9, height: 9).accessibilityLabel("Recording")
                    Text(Duration.seconds(max(0, time)).formatted(.time(pattern: time < 3600 ? .minuteSecond : .hourMinuteSecond)))
                        .monospacedDigit()
                    Button("Finish", action: stop).buttonStyle(.borderedProminent).controlSize(.small)
                }
                if !recording.hearsOthers, recording.app != nil, time > 20 {
                    HStack {
                        Text("No sound from the others yet. Murmel may need the permission “System Audio Recording”.")
                        Button("Open Settings", action: Permission.openSystemAudioSettings)
                        .buttonStyle(.link)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
            }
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
                Text("Writing the transcript…")
                ProgressView(value: share).frame(width: 140)
            case .sound: Text("Saving the sound…")
            case .summary: Text("Writing the summary…")
            }
            if case .transcript = step {} else { ProgressView().controlSize(.small) }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

private struct NotesEditor: View {
    @Binding var text: String

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 15))
            .lineSpacing(5)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 19)  // the editor adds 5 points itself
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Write down what matters to you. The summary pays special attention to it.")
                        .font(.system(size: 15)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 24).allowsHitTesting(false)
                }
            }
    }
}

struct SummaryView: View {
    static let width: CGFloat = 760

    let summary: Summary
    let transcript: Transcript?
    /// Shows the place in the conversation.
    let show: (Int) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(summary.overview).lineSpacing(4).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .copyable { RichText(summary.overview) }
                    if let doubtful = summary.doubtful { DoubtLabel(facts: doubtful, place: "in the conversation") }
                    if let transcript, !transcript.unconfirmed.isEmpty {
                        Text("Not confirmed yet: \(transcript.unconfirmed.formatted()). Click a name in the conversation to confirm it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(summary.sections(transcript ?? .empty)) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title).font(.headline).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .copyable("Copy Section") { section.text }
                        ForEach(section.items.indices, id: \.self) { index in
                            PointView(item: section.items[index], transcript: transcript, show: show)
                        }
                    }
                }
            }
            .font(.system(size: 14))
            .padding(EdgeInsets(top: 4, leading: 24, bottom: 32, trailing: 24))
            .frame(maxWidth: Self.width + 48, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct DoubtLabel: View {
    let facts: [String]
    let place: String

    var body: some View {
        Label("Please check \(facts.formatted()): not said \(place) in this form.", systemImage: "questionmark.circle")
            .font(.caption).foregroundStyle(.orange)
    }
}

private struct PointView: View {
    let item: Summary.Section.Item
    let transcript: Transcript?
    let show: (Int) -> Void

    private var text: Text {
        let person = item.person.isEmpty ? Text("") : Text("\(Text(item.person).bold())  ")
        let due = item.due.isEmpty ? Text("") : Text("  \(item.due)").foregroundStyle(.secondary)
        return Text("\(person)\(item.point.text)\(due)")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 3) {
                text.lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let doubtful = item.point.doubtful {
                    DoubtLabel(facts: doubtful, place: "at this place")
                }
            }
            Spacer(minLength: 12)
            if let turn = transcript?.turns.first(where: { $0.id == item.point.turns.first }) {
                Button(turn.clock) { show(turn.id) }
                    .buttonStyle(.plain).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .help("Show in the conversation")
            }
        }
        // Alone, a point is a sentence and not a list.
        .copyable { RichText([item.person.isEmpty ? .paragraph(item.point.text) : .paragraph(lead: item.person, item.point.text)]) }
    }
}

private struct TurnView: View {
    let turn: Turn
    let speaker: Speaker?
    let attendees: [String]
    let isTarget: Bool
    let isPlaying: Bool
    let play: (() -> Void)?
    let rename: ((String) -> Void)?
    @State private var isNaming = false

    private var label: String { speaker?.label ?? (turn.speaker == 0 ? "Me" : "Others") }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Button(label) { isNaming = true }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(turn.speaker == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(SpeakerColor.of(turn.speaker)))
                    .disabled(rename == nil)
                    .help(rename == nil ? "" : "Change the name")
                    .popover(isPresented: $isNaming, arrowEdge: .bottom) {
                        if let rename {
                            NameEditor(speaker: speaker, attendees: attendees) {
                                isNaming = false
                                rename($0)
                            }
                        }
                    }
                Text(turn.clock).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                if let play {
                    Button(isPlaying ? "Stop" : "Play", systemImage: isPlaying ? "stop.fill" : "play.fill", action: play)
                        .labelStyle(.iconOnly).buttonStyle(.plain).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Text(turn.text).lineSpacing(3).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .copyable { RichText(turn.text) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(isTarget ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .padding(-8)
    }
}

enum SpeakerColor {
    private static let all: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]
    static func of(_ speaker: Int) -> Color { all[(speaker - 1) % all.count] }
}

struct NameEditor: View {
    let speaker: Speaker?
    let attendees: [String]
    let done: (String) -> Void
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let guess = speaker?.guess {
                VStack(alignment: .leading, spacing: 4) {
                    Text(guess.source == .voice ? "The voice sounds like \(guess.name)." : "Introduced as \(guess.name):")
                    if let quote = guess.quote { Text("“\(quote)”").italic().foregroundStyle(.secondary).lineLimit(3) }
                }
                .font(.callout)
                Button("Yes, this is \(guess.name)") { done(guess.name) }.buttonStyle(.borderedProminent)
                Divider()
            }
            TextField("Name", text: $name).onSubmit { if !name.isEmpty { done(name) } }
            if !attendees.isEmpty {
                Text("Invited").font(.caption).foregroundStyle(.secondary)
                ForEach(attendees, id: \.self) { person in
                    Button(person) { done(person) }.buttonStyle(.link)
                }
            }
            Text("Murmel remembers the voice for the next meeting.").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 260, alignment: .leading)
        .onAppear { name = speaker?.name ?? "" }
    }
}

/// Plays one turn of a meeting.
@MainActor @Observable final class Player {
    private var player: AVAudioPlayer?
    private var turn: Int?
    private var end: Task<Void, Never>?

    func isPlaying(_ turn: Turn) -> Bool { self.turn == turn.id }

    func toggle(_ turn: Turn, in file: URL) {
        let wasPlaying = isPlaying(turn)
        stop()
        guard !wasPlaying, let player = try? AVAudioPlayer(contentsOf: file) else { return }
        self.player = player
        self.turn = turn.id
        player.currentTime = max(0, turn.start - 0.2)
        player.play()
        end = Task {
            try? await Task.sleep(for: .seconds(turn.end - turn.start + 0.6))
            if !Task.isCancelled { stop() }
        }
    }

    func stop() {
        end?.cancel()
        player?.stop()
        player = nil
        turn = nil
    }
}
