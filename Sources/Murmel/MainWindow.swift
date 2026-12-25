import MurmelCore
import SwiftUI

/// The pages in the sidebar.
enum Page: Hashable {
    case home, meetings, dictations
    case project(Project.ID)
}

/// Pages and projects on the left, the chosen one on the right.
struct MainWindow: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model).navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            NavigationStack(path: opened) {
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.page)
                    .navigationDestination(for: URL.self) { folder in
                        if let entry = model.meetings.entries.first(where: { $0.id == folder }) {
                            MeetingView(meetings: model.meetings, projects: model.projects, meeting: entry.meeting).id(folder)
                                .background(Theme.page)
                        }
                    }
                    .toolbar { toolbar }
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            }
        }
        .searchable(text: $model.search, placement: .sidebar, prompt: "Search everything")
        .onChange(of: model.search) {
            // The results are a page, and an open meeting would hide them.
            if !model.search.isEmpty { model.meetings.selection = nil }
        }
        .frame(minWidth: 860, minHeight: 520)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.projects.load() }
        .alert("That did not work", isPresented: Binding(get: { model.projects.problem != nil }, set: { if !$0 { model.projects.problem = nil } })) {
        } message: {
            Text(model.projects.problem ?? "")
        }
    }

    /// The open meeting lies on top of the page it was opened from.
    private var opened: Binding<[URL]> {
        Binding(get: { model.meetings.selection.map { [$0] } ?? [] }, set: { model.meetings.selection = $0.last })
    }

    @ViewBuilder private var page: some View {
        if !model.search.isEmpty {
            EntryPage(model: model, title: "Search", entries: model.entries.filter { $0.matches(model.search) }) {
                ContentUnavailableView.search(text: model.search)
            }
        } else {
            switch model.page {
            case .home, nil: HomePage(model: model)
            case .meetings:
                EntryPage(model: model, title: "Meetings", entries: model.entries.filter { if case .meeting = $0 { true } else { false } }) {
                    ContentUnavailableView {
                        Label("No meetings yet", systemImage: "person.wave.2")
                    } description: {
                        Text("Murmel offers to take notes when a call starts. You can also start by yourself.")
                    } actions: {
                        Button("Start Meeting") { Task { await model.meetings.start() } }
                    }
                }
            case .dictations:
                EntryPage(model: model, title: "Dictations", entries: model.entries.filter { if case .dictation = $0 { true } else { false } }) {
                    TryDictation()
                }
            case .project(let id):
                if let project = model.projects[id] { ProjectPage(model: model, project: project).id(id) }
                else { ContentUnavailableView("This project is gone", systemImage: "folder") }
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if let recording = model.meetings.recording {
                Button { model.meetings.selection = recording.meeting.folder } label: {
                    Label("Recording", systemImage: "record.circle.fill").foregroundStyle(.red)
                }
                .labelStyle(.titleAndIcon).help("Open the meeting that is being recorded")
            } else {
                Button("Start Meeting", systemImage: "record.circle") { Task { await model.meetings.start() } }
                    .labelStyle(.titleAndIcon).help("Record the microphone and the Mac's sound")
            }
        }
    }
}

private struct Sidebar: View {
    @Bindable var model: AppModel
    @State private var isTargeted: Project.ID?
    @State private var isNewTargeted = false

    var body: some View {
        let known = Set(model.entries.map(\.id))
        List(selection: Binding(get: { model.search.isEmpty ? model.page : nil }, set: { if let page = $0 { model.show(page) } })) {
            Label("Home", systemImage: "house").tag(Page.home)
            Label("Meetings", systemImage: "person.wave.2").tag(Page.meetings)
            Label("Dictations", systemImage: "text.quote").tag(Page.dictations)
            Section("Projects") {
                ForEach(model.projects.all) { project in
                    Label {
                        Text(project.name).lineLimit(1)
                    } icon: {
                        Image(systemName: "folder.fill").foregroundStyle(project.color.color)
                    }
                    .badge(project.items.count(where: known.contains) + (model.projects.files[project.id]?.count ?? 0))
                    .padding(.vertical, 1)
                    .listRowBackground(isTargeted == project.id ? RoundedRectangle(cornerRadius: 6).fill(project.color.color.opacity(0.25)).padding(.horizontal, 10) : nil)
                    .takesDrops(isTargeted: Binding(
                        get: { isTargeted == project.id },
                        set: { isOver in
                            if isOver { isTargeted = project.id } else if isTargeted == project.id { isTargeted = nil }
                        })
                    ) { model.projects.drop($0, on: project) }
                    .contextMenu { ProjectActions(model: model, project: project) }
                    .tag(Page.project(project.id))
                }
                Button("New Project", systemImage: "plus") { model.createProject() }
                    .buttonStyle(.plain).foregroundStyle(isNewTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .help("You can also drop something here")
                    .takesDrops(isTargeted: $isNewTargeted) { model.createProject(with: $0) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                StatusLine(model: model)
                SettingsLink { Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Settings")
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
        }
    }
}

/// Says in one line whether Murmel is ready.
private struct StatusLine: View {
    let model: AppModel

    var body: some View {
        Group {
            switch model.status {
            case .loading: Text("Loading models…")
            case .failed(let reason): Text(reason).foregroundStyle(.orange)
            case .ready:
                if model.hearsKey { Text("Hold right ⌥ and speak") } else { Text("Dictation key not allowed yet").foregroundStyle(.orange) }
            }
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A page with a title and entries by day.
struct EntryPage<Empty: View>: View {
    let model: AppModel
    let title: String
    let entries: [LibraryEntry]
    @ViewBuilder let empty: Empty

    var body: some View {
        if entries.isEmpty {
            empty
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(Theme.title)
                    DayList(model: model, days: Day.group(entries))
                }
                .pageWidth()
            }
        }
    }
}

extension View {
    func pageWidth() -> some View {
        padding(EdgeInsets(top: 12, leading: 32, bottom: 40, trailing: 32))
            .frame(maxWidth: Theme.width + 64, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}
