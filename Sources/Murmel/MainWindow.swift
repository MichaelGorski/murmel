import MurmelCore
import SwiftUI

/// The pages in the sidebar.
enum Page: Hashable {
    case home, meetings, insights, dictionary, snippets, style, transforms, notes
    case project(Project.ID)

    static let main: [Page] = [.home, .meetings, .insights, .dictionary, .snippets, .style, .transforms, .notes]

    var name: String {
        switch self {
        case .home: "Home"
        case .meetings: "Meetings"
        case .insights: "Insights"
        case .dictionary: "Dictionary"
        case .snippets: "Snippets"
        case .style: "Style"
        case .transforms: "Transforms"
        case .notes: "Notes"
        case .project: "Project"
        }
    }
    var symbol: String {
        switch self {
        case .home: "square.grid.2x2"
        case .meetings: "person.wave.2"
        case .insights: "chart.bar"
        case .dictionary: "character.book.closed"
        case .snippets: "scissors"
        case .style: "textformat"
        case .transforms: "wand.and.sparkles"
        case .notes: "note.text"
        case .project: "folder"
        }
    }
}

/// The sidebar lies on the desk, the chosen page on a sheet beside it.
struct MainWindow: View {
    @Bindable var model: AppModel
    @AppStorage("showsSidebar") private var showsSidebar = true

    var body: some View {
        HStack(spacing: 0) {
            if showsSidebar {
                Sidebar(model: model).frame(width: 212).transition(.move(edge: .leading).combined(with: .opacity))
            }
            VStack(spacing: 0) {
                WindowHeader(model: model, showsSidebar: $showsSidebar)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.page)
                    .clipShape(.rect(cornerRadius: 18))
                    .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.line) }
                    .padding(EdgeInsets(top: 0, leading: showsSidebar ? 0 : 8, bottom: 8, trailing: 8))
            }
        }
        .background(Theme.desk)
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .ignoresSafeArea()
        .frame(minWidth: 940, minHeight: 600)
        .sheet(item: $model.settings) { page in SettingsSheet(model: model, page: page) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.reload() }
        .modifier(Problems(model: model))
    }

    @ViewBuilder private var content: some View {
        if let folder = model.meetings.selection, let entry = model.meetings.entries.first(where: { $0.id == folder }) {
            MeetingView(model: model, meeting: entry.meeting).id(folder)
        } else if !model.search.isEmpty {
            SearchPage(model: model)
        } else {
            switch model.page {
            case .home, nil: HomePage(model: model)
            case .meetings: MeetingsPage(model: model)
            case .insights: InsightsPage(model: model)
            case .dictionary: DictionaryPage(model: model)
            case .snippets: SnippetsPage(model: model)
            case .style: StylePage(model: model)
            case .transforms: TransformsPage(model: model)
            case .notes: NotesPage(model: model)
            case .project(let id):
                if let project = model.projects[id] { ProjectPage(model: model, project: project).id(id) }
                else { EmptyNote(title: "This project is gone", symbol: "folder", text: "Its meetings, dictations and notes are still in Murmel.") }
            }
        }
    }
}

/// Every part of the app can have something to say; one alert at a time.
private struct Problems: ViewModifier {
    @Bindable var model: AppModel

    private var text: String? {
        model.projects.problem ?? model.meetings.problem ?? model.history.problem ?? model.language.problem ?? model.notes.problem
    }

    func body(content: Content) -> some View {
        content.alert("That did not work", isPresented: Binding(get: { text != nil }, set: { if !$0 { clear() } })) {
        } message: {
            Text(text ?? "")
        }
    }

    private func clear() {
        if model.projects.problem != nil { model.projects.problem = nil }
        else if model.meetings.problem != nil { model.meetings.problem = nil }
        else if model.history.problem != nil { model.history.problem = nil }
        else if model.language.problem != nil { model.language.problem = nil }
        else { model.notes.problem = nil }
    }
}

/// The strip above the sheet: moves the window, searches, records, changes the look.
private struct WindowHeader: View {
    @Bindable var model: AppModel
    @Binding var showsSidebar: Bool
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            if !showsSidebar {
                SidebarButton(showsSidebar: $showsSidebar).padding(.leading, 78)
            }
            Spacer()
            if model.isSearching {
                SearchField(text: $model.search, prompt: "Search everything")
                    .frame(width: 300).focused($isFocused)
                    .onAppear { isFocused = true }
                    .onExitCommand(perform: endSearch)
                Button("Done", action: endSearch).buttonStyle(.quiet).font(.system(size: 13))
            } else {
                Button("Search", systemImage: "magnifyingglass") { model.isSearching = true }
                    .labelStyle(.iconOnly).buttonStyle(.quiet).help("Search everything (⌘F)")
            }
            RecordButton(meetings: model.meetings)
            Button("Light or Dark", systemImage: scheme == .dark ? "sun.max" : "moon") { model.preferences.look = scheme == .dark ? .light : .dark }
                .labelStyle(.iconOnly).buttonStyle(.quiet).help(scheme == .dark ? "Light" : "Dark")
        }
        .font(.system(size: 14))
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents(true) }
    }

    private func endSearch() {
        model.search = ""
        model.isSearching = false
    }
}

struct SidebarButton: View {
    @Binding var showsSidebar: Bool

    var body: some View {
        Button("Sidebar", systemImage: "sidebar.leading") { withAnimation(.snappy(duration: 0.22)) { showsSidebar.toggle() } }
            .labelStyle(.iconOnly).buttonStyle(.quiet).font(.system(size: 14)).help("Show or hide the sidebar")
    }
}

/// Starts a meeting, or leads to the one that runs.
private struct RecordButton: View {
    let meetings: MeetingController

    var body: some View {
        if let recording = meetings.recording {
            Button { meetings.selection = recording.meeting.folder } label: {
                HStack(spacing: 6) {
                    Circle().fill(recording.isPaused ? Theme.orange : Theme.red).frame(width: 8, height: 8)
                    RecordingTime(recording: recording)
                }
                .font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 6)
            }
            .buttonStyle(.quiet).help("Open the meeting that is being recorded")
        } else {
            Button("Start Meeting", systemImage: "record.circle") { Task { await meetings.start() } }
                .labelStyle(.iconOnly).buttonStyle(.quiet).help("Record a meeting")
        }
    }
}

struct RecordingTime: View {
    let recording: MeetingController.Recording

    var body: some View {
        TimelineView(.periodic(from: recording.start, by: 1)) { context in
            Text(Self.text(recording.seconds(at: context.date))).monospacedDigit()
        }
        .accessibilityLabel(recording.isPaused ? "Paused" : "Recording")
    }

    static func text(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds < 3600 ? .minuteSecond : .hourMinuteSecond))
    }
}

/// Everything that contains the searched words, by day.
private struct SearchPage: View {
    let model: AppModel

    var body: some View {
        let entries = model.entries.filter { $0.matches(model.search) }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                PageHeader(title: "Search") { Text(entries.count == 1 ? "1 result" : "\(entries.count) results").foregroundStyle(.secondary) }
                if entries.isEmpty {
                    EmptyNote(title: "Nothing found", symbol: "magnifyingglass", text: "No meeting, dictation or note contains “\(model.search)”.")
                } else {
                    DayList(model: model, days: Day.group(entries))
                }
            }
            .pageWidth()
        }
    }
}
