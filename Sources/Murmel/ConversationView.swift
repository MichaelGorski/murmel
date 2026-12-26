import AVFoundation
import MurmelCore
import SwiftUI

/// What was said, with names, search and corrections.
struct ConversationView: View {
    let model: AppModel
    let meeting: Meeting
    let info: MeetingInfo
    let transcript: Transcript?
    let turns: [Turn]
    let pauses: [MeetingInfo.Pause]
    let isRecording: Bool
    @State private var player = Player()
    @State private var search = ""
    @State private var isSearching = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let found = search.isEmpty ? turns : turns.filter { $0.text.localizedStandardContains(search) || label($0).localizedStandardContains(search) }
        let canPlay = transcript != nil && FileManager.default.fileExists(atPath: meeting.audio.path)
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if isSearching {
                    SearchField(text: $search, prompt: "Search the conversation").focused($isSearchFocused).onAppear { isSearchFocused = true }.onExitCommand(perform: endSearch)
                    Button("Done", action: endSearch).buttonStyle(.quiet).font(.system(size: 12.5))
                } else {
                    Text("Conversation").font(.system(size: 13.5, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Search", systemImage: "magnifyingglass") { isSearching = true }.labelStyle(.iconOnly).buttonStyle(.quiet).help("Search the conversation").disabled(turns.isEmpty)
                    CopyButton(title: "Copy Conversation") { (transcript ?? Transcript(speakers: [], turns: turns)).text }.buttonStyle(.quiet).disabled(turns.isEmpty)
                }
            }
            .padding(EdgeInsets(top: 26, leading: 18, bottom: 8, trailing: 14))
            if turns.isEmpty {
                EmptyNote(title: isRecording ? "Listening…" : "Nothing said", symbol: "waveform", text: isRecording ? "What is said appears here after a short pause." : "")
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if found.isEmpty { Text("Nobody said “\(search)”.").font(Theme.body).foregroundStyle(.secondary) }
                            ForEach(found) { turn in
                                if search.isEmpty, let pause = pause(before: turn) { PauseLine(seconds: pause.seconds) }
                                TurnView(
                                    turn: turn, speaker: transcript?.speakers.first { $0.id == turn.speaker }, attendees: info.attendees, isTarget: model.target == turn.id,
                                    isPlaying: player.isPlaying(turn), search: search, play: canPlay ? { player.toggle(turn, in: meeting.audio) } : nil,
                                    rename: transcript == nil ? nil : { model.meetings.rename(turn.speaker, in: meeting, to: $0) },
                                    edit: transcript == nil ? nil : { model.meetings.edit(turn, in: meeting, to: $0) },
                                    locate: search.isEmpty ? nil : {
                                        endSearch()
                                        model.target = turn.id
                                    }
                                )
                                .id(turn.id)
                            }
                        }
                        .padding(EdgeInsets(top: 8, leading: 18, bottom: 24, trailing: 18))
                    }
                    .onChange(of: model.jumps, initial: true) {
                        guard let target = model.target else { return }
                        endSearch()
                        // A list that has just appeared has to know its rows first.
                        Task {
                            try? await Task.sleep(for: .milliseconds(80))
                            withAnimation { proxy.scrollTo(target, anchor: .center) }
                        }
                    }
                    .onChange(of: isRecording ? turns.count : 0) { if let last = turns.last, isRecording { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
                }
            }
        }
        .onDisappear {
            player.stop()
            model.target = nil
        }
    }

    private func endSearch() {
        search = ""
        isSearching = false
    }

    private func label(_ turn: Turn) -> String { transcript?.label(turn.speaker) ?? (turn.speaker == 0 ? "Me" : "Others") }

    /// The break that lies between this turn and the one before.
    private func pause(before turn: Turn) -> MeetingInfo.Pause? {
        let before = turns.last { $0.start < turn.start }
        return pauses.last { $0.at <= turn.start + 0.5 && $0.at > (before?.start ?? -1) }
    }
}

private struct PauseLine: View {
    let seconds: TimeInterval

    var body: some View {
        HStack(spacing: 8) {
            Theme.line.frame(height: 1)
            Text("Paused for \(seconds < 60 ? "\(max(1, Int(seconds))) s" : MeetingInfo.length(seconds))").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
            Theme.line.frame(height: 1)
        }
    }
}

private struct TurnView: View {
    let turn: Turn
    let speaker: Speaker?
    let attendees: [String]
    let isTarget: Bool
    let isPlaying: Bool
    let search: String
    let play: (() -> Void)?
    let rename: ((String) -> Void)?
    /// Nil takes the turn out.
    let edit: ((String?) -> Void)?
    /// Leaves the search and shows this turn among the others.
    let locate: (() -> Void)?
    @State private var isNaming = false
    @State private var isEditing = false

    private var label: String { speaker?.label ?? (turn.speaker == 0 ? "Me" : "Others") }

    private var text: AttributedString {
        var text = AttributedString(turn.text)
        guard !search.isEmpty else { return text }
        var rest = text.startIndex..<text.endIndex
        while let match = text[rest].range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[match].backgroundColor = Theme.accent.opacity(0.22)
            rest = match.upperBound..<text.endIndex
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Button { isNaming = true } label: {
                    HStack(spacing: 6) {
                        Circle().fill(SpeakerColor.of(turn.speaker)).frame(width: 7, height: 7)
                        Text(label).font(.system(size: 12.5, weight: .semibold))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(rename == nil).help(rename == nil ? "" : "Change the name")
                .popover(isPresented: $isNaming, arrowEdge: .bottom) {
                    if let rename {
                        NameEditor(speaker: speaker, attendees: attendees) {
                            isNaming = false
                            rename($0)
                        }
                    }
                }
                Text(turn.clock).font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
                if let play {
                    Button(isPlaying ? "Stop" : "Play", systemImage: isPlaying ? "stop.fill" : "play.fill", action: play)
                        .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 9)).foregroundStyle(.tertiary).help(isPlaying ? "Stop" : "Play this passage")
                }
                if let locate { Button("Show Here", action: locate).buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.accent) }
            }
            if isEditing, let edit {
                TextCorrection(text: turn.text) { new in
                    isEditing = false
                    if let new, new != turn.text { edit(new) }
                }
            } else {
                Text(text).font(Theme.body).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .copyable(edit: edit == nil ? nil : { isEditing = true }, remove: edit.map { edit in { edit(nil) } }) { RichText(turn.text) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8).background(Theme.accent.opacity(isTarget ? 0.12 : 0), in: .rect(cornerRadius: 8)).padding(-8)
    }
}

enum SpeakerColor {
    private static let all: [Project.Color] = [.blue, .orange, .teal, .yellow, .pink, .green, .purple, .red]
    /// 0 is the user.
    static func of(_ speaker: Int) -> Color { speaker == 0 ? Theme.ink.opacity(0.7) : all[(speaker - 1) % all.count].color }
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
                .font(Theme.body)
                Button("Yes, this is \(guess.name)") { done(guess.name) }.buttonStyle(.ink)
                Theme.line.frame(height: 1)
            }
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit { if !name.isEmpty { done(name) } }
            if !attendees.isEmpty {
                Text("Invited").font(.system(size: 11.5)).foregroundStyle(.secondary)
                ForEach(attendees, id: \.self) { person in Button(person) { done(person) }.buttonStyle(.plain).foregroundStyle(Theme.accent) }
            }
            Text("Murmel remembers the voice for the next meeting.").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(width: 260, alignment: .leading)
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
