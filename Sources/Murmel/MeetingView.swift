import AVFoundation
import MurmelCore
import SwiftUI

/// One meeting: own notes and the summary in front, the conversation beside them.
struct MeetingView: View {
    let meetings: MeetingController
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
            parts.append(Duration.seconds(max(60, end.timeIntervalSince(info.start))).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
        }
        if let app = info.app { parts.append(app) }
        return parts.joined(separator: " · ")
    }

    // MARK: Notes and summary

    @ViewBuilder private var front: some View {
        if summary != nil {
            Picker("Show", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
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
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Copy Summary") { copy(summary?.markdown(transcript ?? Transcript(speakers: [], turns: []))) }
                    .disabled(summary == nil)
                Button("Copy Transcript") { copy(transcript?.markdown) }.disabled(transcript == nil)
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

    private func copy(_ text: String?) {
        guard let text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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
                        Button("Open Settings") {
                            NSWorkspace.shared.open(
                                URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")!)
                        }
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
    let summary: Summary
    let transcript: Transcript?
    /// Shows the place in the conversation.
    let show: (Int) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(summary.overview).lineSpacing(4).textSelection(.enabled)
                    if let doubtful = summary.doubtful { DoubtLabel(facts: doubtful, place: "in the conversation") }
                    if let transcript, !transcript.unconfirmed.isEmpty {
                        Text("Not confirmed yet: \(transcript.unconfirmed.formatted()). Click a name in the conversation to confirm it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                section(summary.isGerman ? "Entscheidungen" : "Decisions", summary.decisions) { Text($0.text) }
                section(summary.isGerman ? "Aufgaben" : "Tasks", summary.tasks, point: \.point) { task in
                    let who = task.person.isEmpty ? Text("") : Text("\(Text(transcript?.marked(task.person) ?? task.person).bold())  ")
                    let due = task.due.isEmpty ? Text("") : Text("  \(task.due)").foregroundStyle(.secondary)
                    return Text("\(who)\(task.point.text)\(due)")
                }
                section(summary.isGerman ? "Offene Fragen" : "Open questions", summary.questions) { Text($0.text) }
                ForEach(summary.topics, id: \.title) { topic in
                    section(topic.title, topic.points) { Text($0.text) }
                }
            }
            .font(.system(size: 14))
            .padding(EdgeInsets(top: 4, leading: 24, bottom: 32, trailing: 24))
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section(_ title: String, _ points: [Summary.Point], text: @escaping (Summary.Point) -> Text) -> some View {
        section(title, points, point: \.self, text: text)
    }

    @ViewBuilder private func section<Item>(
        _ title: String, _ items: [Item], point: KeyPath<Item, Summary.Point>, text: @escaping (Item) -> Text
    ) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                ForEach(items.indices, id: \.self) { index in
                    PointView(text: text(items[index]), point: items[index][keyPath: point], transcript: transcript, show: show)
                }
            }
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
    let text: Text
    let point: Summary.Point
    let transcript: Transcript?
    let show: (Int) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 3) {
                text.lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let doubtful = point.doubtful {
                    DoubtLabel(facts: doubtful, place: "at this place")
                }
            }
            Spacer(minLength: 12)
            if let turn = transcript?.turns.first(where: { $0.id == point.turns.first }) {
                Button(turn.clock) { show(turn.id) }
                    .buttonStyle(.plain).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .help("Show in the conversation")
            }
        }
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
