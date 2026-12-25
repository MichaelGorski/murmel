import MurmelCore
import SwiftUI

enum Theme {
    /// A sheet of paper and the cards on it.
    static let page = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(white: 0.11, alpha: 1) : NSColor(red: 0.982, green: 0.978, blue: 0.970, alpha: 1) })
    static let card = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(white: 0.155, alpha: 1) : .white })
    static let line = Color.primary.opacity(0.09)
    static let width: CGFloat = 860
    static let title = Font.system(size: 30, weight: .medium, design: .serif)
}

private extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension View {
    func card() -> some View {
        background(Theme.card, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line) }
    }
}

/// One thing in the library, whatever kind it is.
enum LibraryEntry: Identifiable {
    case meeting(MeetingController.Entry)
    case dictation(Dictation)

    var id: EntryID {
        switch self {
        case .meeting(let entry): .meeting(entry.meeting.folder.lastPathComponent)
        case .dictation(let dictation): .dictation(dictation.date)
        }
    }

    var date: Date {
        switch self {
        case .meeting(let entry): entry.info.start
        case .dictation(let dictation): dictation.date
        }
    }

    func matches(_ search: String) -> Bool {
        switch self {
        case .meeting(let entry): entry.searchText.localizedStandardContains(search)
        case .dictation(let dictation): dictation.text.localizedStandardContains(search) || dictation.raw.localizedStandardContains(search)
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

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(days) { day in
                Text(day.title()).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, 14)
                    .accessibilityAddTraits(.isHeader)
                LazyVStack(spacing: 0) {
                    ForEach(day.entries) { entry in
                        if entry.id != day.entries.first?.id { Theme.line.frame(height: 1).padding(.leading, 76) }
                        EntryRow(model: model, entry: entry, showsProject: showsProject)
                    }
                }
                .card()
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

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(entry.date.formatted(date: .omitted, time: .shortened))
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                CopyButton { text }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .opacity(isHovered || isFocused ? 1 : 0)
                Menu("More", systemImage: "ellipsis") { menu }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).labelStyle(.iconOnly)
                    .foregroundStyle(.secondary).frame(width: 18)
                    .opacity(isHovered || isFocused ? 1 : 0)
                if showsProject {
                    let project = model.projects.project(of: entry.id)
                    // Always takes its place, so that the buttons of all rows stand below each other.
                    Circle().fill(project?.color.color ?? .clear).frame(width: 8, height: 8)
                        .help(project?.name ?? "").accessibilityLabel(project.map { "Project \($0.name)" } ?? "").accessibilityHidden(project == nil)
                }
            }
        }
        .padding(EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 14))
        .background(Color.primary.opacity(isHovered ? 0.035 : 0))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture(perform: open)
        .focusable()
        .focused($isFocused)
        .onKeyPress(keys: [.return, .space]) { _ in
            open()
            return .handled
        }
        .onCopyCommand { [NSItemProvider(object: text.plain as NSString)] }
        .contextMenu { menu }
        .draggable(DraggedEntry(item: entry.id, text: text.plain)) {
            Label(title, systemImage: symbol).lineLimit(1).padding(8).frame(maxWidth: 260).card()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
    }

    @ViewBuilder private var content: some View {
        switch entry {
        case .dictation(let dictation):
            Text(showsOriginal ? dictation.raw : dictation.text)
                .foregroundStyle(showsOriginal ? .secondary : .primary)
                .lineSpacing(3).lineLimit(isExpanded ? nil : 3)
        case .meeting(let meeting):
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Image(systemName: symbol).foregroundStyle(.tint).imageScale(.small).accessibilityLabel("Meeting")
                    Text(title).fontWeight(.semibold).lineLimit(1)
                    if model.meetings.recording?.meeting == meeting.meeting {
                        Text("Recording").font(.caption.weight(.medium)).foregroundStyle(.red)
                    } else if model.meetings.working[meeting.id] != nil {
                        ProgressView().controlSize(.mini).accessibilityLabel("Working")
                    } else if meeting.info.failure != nil {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("Not finished")
                    }
                }
                if let overview = meeting.overview {
                    Text(overview).foregroundStyle(.secondary).lineSpacing(2).lineLimit(2)
                }
                if !meeting.details.isEmpty { Text(meeting.details).font(.caption).foregroundStyle(.tertiary) }
            }
        }
    }

    private var symbol: String {
        switch entry {
        case .meeting: "person.wave.2"
        case .dictation: "text.quote"
        }
    }

    private var title: String {
        switch entry {
        case .meeting(let meeting): meeting.info.displayTitle
        case .dictation(let dictation): dictation.text
        }
    }

    private var text: RichText {
        switch entry {
        case .dictation(let dictation): RichText(showsOriginal ? dictation.raw : dictation.text)
        case .meeting(let entry):
            entry.meeting.text
        }
    }

    private func open() {
        switch entry {
        case .meeting(let meeting): model.meetings.selection = meeting.id
        case .dictation: withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Copy", systemImage: "square.on.square") { text.copy() }
        ProjectMenu(projects: model.projects, item: entry.id)
        switch entry {
        case .dictation(let dictation):
            if dictation.raw != dictation.text {
                Button(showsOriginal ? "Show Cleaned Text" : "Show Original", systemImage: showsOriginal ? "wand.and.sparkles" : "waveform") { showsOriginal.toggle() }
            }
            if let app = dictation.app { Divider(); Text("Dictated in \(app)") }
        case .meeting(let entry):
            Button("Open", systemImage: "arrow.up.forward") { open() }
            Button("Show in Finder", systemImage: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([entry.meeting.folder]) }
            Divider()
            Button("Move to Trash", systemImage: "trash", role: .destructive) { model.meetings.moveToTrash(entry.meeting) }
                .disabled(model.meetings.recording?.meeting == entry.meeting || model.meetings.working[entry.id] != nil)
        }
    }
}

extension MeetingController.Entry {
    /// Length and app.
    var details: String {
        [info.end.map { MeetingInfo.length($0.timeIntervalSince(info.start)) }, info.app].compactMap(\.self).joined(separator: " · ")
    }
}

extension MeetingInfo {
    var displayTitle: String {
        title.isEmpty ? "Meeting at \(start.formatted(date: .omitted, time: .shortened))" : title
    }

    static func length(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
