import MurmelCore
import SwiftUI

/// All meetings and dictations on the left, the chosen one on the right.
struct MainWindow: View {
    let model: AppModel
    @State private var search = ""

    private static let dictations = URL(filePath: "/dictations")

    private var meetings: MeetingController { model.meetings }
    private var found: [MeetingController.Entry] {
        search.isEmpty ? meetings.entries : meetings.entries.filter { $0.searchText.localizedStandardContains(search) }
    }

    var body: some View {
        @Bindable var meetings = meetings
        NavigationSplitView {
            List(selection: $meetings.selection) {
                Label("Dictations", systemImage: "text.cursor").tag(Self.dictations)
                ForEach(Self.sections(found), id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.entries) { entry in
                            MeetingRow(
                                entry: entry, isRecording: meetings.recording?.meeting == entry.meeting,
                                isWorking: meetings.working[entry.id] != nil
                            )
                            .tag(entry.id)
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.meeting.folder]) }
                                Button("Move to Trash", role: .destructive) { meetings.moveToTrash(entry.meeting) }
                                    .disabled(meetings.recording?.meeting == entry.meeting || meetings.working[entry.id] != nil)
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            if meetings.selection == Self.dictations {
                DictationList(dictations: model.dictations, search: search)
            } else if let entry = meetings.entries.first(where: { $0.id == meetings.selection }) {
                MeetingView(meetings: meetings, meeting: entry.meeting).id(entry.id)
            } else {
                ContentUnavailableView {
                    Label("No meeting selected", systemImage: "waveform")
                } description: {
                    Text("Murmel offers to take notes when a call starts. You can also start by yourself.")
                } actions: {
                    Button("Start Meeting") { Task { await meetings.start() } }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if meetings.recording == nil {
                    Button("Start Meeting", systemImage: "record.circle") { Task { await meetings.start() } }
                        .help("Record the microphone and the Mac's sound")
                }
            }
        }
        .frame(minWidth: 820, minHeight: 480)
    }

    static func sections(_ entries: [MeetingController.Entry], now: Date = .now) -> [(title: String, entries: [MeetingController.Entry])] {
        let calendar = Calendar.current
        var sections: [(title: String, entries: [MeetingController.Entry])] = []
        for entry in entries {
            let date = entry.info.start
            let title =
                calendar.isDate(date, inSameDayAs: now) ? "Today"
                : calendar.isDate(date, inSameDayAs: now.addingTimeInterval(-86_400)) ? "Yesterday"
                : date.formatted(.dateTime.month(.wide).year())
            if sections.last?.title == title { sections[sections.count - 1].entries.append(entry) }
            else { sections.append((title, [entry])) }
        }
        return sections
    }
}

private struct MeetingRow: View {
    let entry: MeetingController.Entry
    let isRecording: Bool
    let isWorking: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.info.displayTitle).lineLimit(1)
                Text(entry.info.start.formatted(.dateTime.day().month(.abbreviated).hour().minute())).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if isRecording {
                Image(systemName: "record.circle.fill").foregroundStyle(.red).accessibilityLabel("Recording")
            } else if isWorking {
                ProgressView().controlSize(.mini).accessibilityLabel("Working")
            }
        }
        .padding(.vertical, 2)
    }
}

extension MeetingInfo {
    var displayTitle: String {
        title.isEmpty ? "Meeting at \(start.formatted(date: .omitted, time: .shortened))" : title
    }
}

struct DictationList: View {
    let dictations: [Dictation]
    let search: String

    private var found: [Dictation] {
        search.isEmpty ? dictations : dictations.filter { ($0.text + $0.raw).localizedStandardContains(search) }
    }

    var body: some View {
        if found.isEmpty {
            ContentUnavailableView(
                search.isEmpty ? "No dictations yet" : "Nothing found", systemImage: "text.cursor",
                description: Text(search.isEmpty ? "Hold the right Option key, speak and release it." : ""))
        } else {
            List(found) { dictation in
                DictationRow(dictation: dictation)
            }
        }
    }
}

private struct DictationRow: View {
    let dictation: Dictation
    @State private var showsOriginal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(showsOriginal ? dictation.raw : dictation.text).textSelection(.enabled)
                .foregroundStyle(showsOriginal ? .secondary : .primary)
            HStack(spacing: 12) {
                Text([dictation.date.formatted(date: .abbreviated, time: .shortened), dictation.app].compactMap(\.self).joined(separator: " · "))
                    .foregroundStyle(.secondary)
                Spacer()
                if dictation.raw != dictation.text {
                    Button(showsOriginal ? "Show Cleaned Text" : "Show Original") { showsOriginal.toggle() }
                }
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(showsOriginal ? dictation.raw : dictation.text, forType: .string)
                }
            }
            .font(.caption)
            .buttonStyle(.link)
        }
        .padding(.vertical, 6)
    }
}
