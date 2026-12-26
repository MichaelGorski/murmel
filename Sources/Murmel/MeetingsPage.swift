import MurmelCore
import SwiftUI
import UniformTypeIdentifiers

/// Upcoming and past meetings, with a preview beside the list and a field for questions below it.
struct MeetingsPage: View {
    let model: AppModel
    @State private var previewed: EntryID?
    @State private var picksFiles = false
    @State private var isTargeted = false
    @State private var search = ""

    private var entries: [LibraryEntry] {
        let all = model.meetings.entries.map(LibraryEntry.meeting)
        return search.isEmpty ? all : all.filter { $0.matches(search) }
    }

    var body: some View {
        let entries = entries
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageHeader(title: "Meetings") {
                        SearchField(text: $search).frame(width: 170)
                        Button("Import…", systemImage: "square.and.arrow.down") { picksFiles = true }.buttonStyle(.soft).help("Make notes from a sound or video file")
                        if model.meetings.recording == nil {
                            Button("Start Meeting", systemImage: "record.circle") { Task { await model.meetings.start() } }.buttonStyle(.ink)
                        }
                    }
                    Banner(id: "meetings", headline: "Listen, *not* type", text: "Murmel hears both sides of a call, tells the voices apart and writes the summary. Ask the others before you record.") {
                        Button("Copy the Question to Ask") { Consent.copy() }.buttonStyle(BannerButtonStyle())
                    }
                    Upcoming(model: model)
                    ForEach(model.meetings.importing, id: \.self) { name in
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Reading “\(name)”…").font(Theme.body).foregroundStyle(.secondary)
                        }
                    }
                    if entries.isEmpty {
                        if search.isEmpty {
                            EmptyNote(title: "No meetings yet", symbol: "person.wave.2", text: "Murmel offers to take notes when a call starts. You can also start by yourself, or drop a sound file here.")
                        } else {
                            EmptyNote(title: "Nothing found", symbol: "magnifyingglass", text: "No meeting contains “\(search)”.")
                        }
                    } else {
                        DayList(model: model, days: Day.group(entries)) { previewed = $0.id }
                    }
                }
                .pageWidth()
                .padding(.bottom, 56)
            }
            .overlay(alignment: .bottom) { AskBar(model: model, place: .everything, prompt: "Ask about your meetings, dictations and notes") }
            if let entry = shown(entries) {
                Theme.line.frame(width: 1)
                MeetingPreview(model: model, entry: entry).frame(width: 272)
            }
        }
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.audio, .movie], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let files): model.meetings.add(sounds: files)
            case .failure(let error): model.meetings.problem = error.localizedDescription
            }
        }
        .takesDrops(isTargeted: $isTargeted) { dropped in
            let files = dropped.compactMap { if case .file(let file) = $0 { file } else { nil } }
            if files.isEmpty { model.meetings.problem = "Drop sound or video files here." } else { model.meetings.add(sounds: files) }
        }
        .overlay { if isTargeted { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.accent, lineWidth: 3).allowsHitTesting(false) } }
    }

    /// The one under the pointer last, or the newest.
    private func shown(_ entries: [LibraryEntry]) -> MeetingController.Entry? {
        let entry = entries.first { $0.id == previewed } ?? entries.max { $0.date < $1.date }
        if case .meeting(let meeting)? = entry { return meeting }
        return nil
    }
}

private struct Upcoming: View {
    let model: AppModel

    var body: some View {
        if model.calendar.isAllowed {
            let now = Date.now, events = model.calendar.upcoming.filter { $0.end > now }.prefix(3)
            if !events.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Upcoming").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(events) { event in UpcomingRow(model: model, event: event, now: now) }
                }
                .padding(16).background(Theme.soft, in: .rect(cornerRadius: 14))
            }
        } else {
            HStack(spacing: 14) {
                Image(systemName: "calendar").font(.system(size: 18)).foregroundStyle(Theme.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect your calendar").font(.system(size: 13.5, weight: .medium))
                    Text("Titles and names for your notes, and a reminder when a meeting starts.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Connect") {
                    Task {
                        await Permission.calendar.request()
                        await model.calendar.refresh()
                    }
                }
                .buttonStyle(.ink)
            }
            .padding(16).background(Theme.soft, in: .rect(cornerRadius: 14))
        }
    }
}

private struct MeetingPreview: View {
    let model: AppModel
    let entry: MeetingController.Entry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.info.displayTitle).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(entry.info.start.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    if !entry.details.isEmpty { Text(entry.details).font(.system(size: 12.5)).foregroundStyle(.secondary) }
                }
                HStack(spacing: 6) {
                    Button("Open") { model.meetings.selection = entry.id }.buttonStyle(.soft)
                    if entry.overview != nil { CopyButton(title: "Copy") { entry.meeting.text }.buttonStyle(.softRound) }
                }
                Theme.line.frame(height: 1)
                if let overview = entry.overview {
                    Text("Overview").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    Text(overview).font(Theme.body).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(model.meetings.working[entry.id] == nil ? "No summary." : "The summary is being written…").font(Theme.body).foregroundStyle(.secondary)
                }
            }
            .padding(EdgeInsets(top: 34, leading: 20, bottom: 24, trailing: 20))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Questions

/// Asks the library. The answers open above the field.
struct AskBar: View {
    let model: AppModel
    let place: Asker.Place
    let prompt: String
    /// Shows a place in the conversation of the meeting this bar belongs to.
    var show: ((Int) -> Void)?
    @State private var question = ""
    @State private var isOpen = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let asker = model.asker, exchanges = asker.exchanges(in: place)
        VStack(alignment: .leading, spacing: 0) {
            if isOpen {
                HStack {
                    Text("Questions").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Close", systemImage: "chevron.down") { withAnimation(.snappy) { isOpen = false } }.labelStyle(.iconOnly).buttonStyle(.quiet)
                }
                .padding(EdgeInsets(top: 12, leading: 18, bottom: 6, trailing: 12))
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if exchanges.isEmpty, asker.question == nil {
                            Text("Ask for example “What did we decide last week?” The answer comes with the places it was found.").font(Theme.body).foregroundStyle(.secondary)
                        }
                        ForEach(exchanges.suffix(20)) { exchange in
                            ExchangeView(exchange: exchange, open: open) { asker.remove(exchange) }
                        }
                        if let question = asker.question {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(question).font(.system(size: 13.5, weight: .semibold))
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("Reading…").foregroundStyle(.secondary)
                                    Button("Stop") { asker.cancel() }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                                }
                                .font(Theme.body)
                            }
                        }
                        if let problem = asker.problem { Text(problem).font(Theme.body).foregroundStyle(Theme.orange) }
                    }
                    .padding(EdgeInsets(top: 4, leading: 18, bottom: 14, trailing: 18))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
                Theme.line.frame(height: 1)
            }
            HStack(spacing: 10) {
                Image(systemName: "sparkle.magnifyingglass").foregroundStyle(Theme.accent).accessibilityHidden(true)
                TextField(prompt, text: $question).textFieldStyle(.plain).font(.system(size: 13.5)).focused($isFocused).onSubmit(ask)
                if !question.isEmpty {
                    Button("Ask", systemImage: "arrow.up", action: ask).labelStyle(.iconOnly).buttonStyle(.ink).disabled(asker.question != nil)
                } else if !isOpen, !exchanges.isEmpty {
                    Button("Past Questions") { withAnimation(.snappy) { isOpen = true } }.buttonStyle(.soft).controlSize(.small)
                }
            }
            .padding(.leading, 18).padding(.trailing, 8).frame(height: 48)
        }
        .background(Theme.card, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(isFocused ? Theme.accent.opacity(0.6) : Theme.line) }
        .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
        .frame(maxWidth: 720)
        .padding(EdgeInsets(top: 0, leading: 28, bottom: 18, trailing: 28))
        .frame(maxWidth: .infinity)
        // The list fades out below the field.
        .background(alignment: .bottom) {
            LinearGradient(colors: [Theme.page.opacity(0), Theme.page], startPoint: .top, endPoint: .bottom).frame(height: 84).allowsHitTesting(false)
        }
        // Loading the model early hides the wait. Only for somebody who types: the window gives the focus away by itself.
        .onChange(of: question.isEmpty) { if !question.isEmpty { Task { _ = try? await model.engines.large() } } }
    }

    private func ask() {
        guard model.asker.question == nil, !question.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.asker.ask(question, in: place, entries: model.entries)
        question = ""
        withAnimation(.snappy) { isOpen = true }
    }

    private func open(_ source: Ask.Excerpt) {
        if let show, let turn = source.turn, model.meetings.selection.map({ .meeting($0.lastPathComponent) }) == source.id { return show(turn) }
        model.open(source)
    }
}

private struct ExchangeView: View {
    let exchange: Ask.Exchange
    let open: (Ask.Excerpt) -> Void
    let remove: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(exchange.question).font(.system(size: 13.5, weight: .semibold)).textSelection(.enabled)
                Spacer()
                HStack(spacing: 0) {
                    if !exchange.answer.points.isEmpty { CopyButton { RichText(exchange.answer.points.map { .paragraph($0.text) }) }.buttonStyle(.quiet) }
                    Button("Remove", systemImage: "trash", action: remove).labelStyle(.iconOnly).buttonStyle(.quiet)
                }
                .opacity(isHovered ? 1 : 0)
            }
            if exchange.answer.points.isEmpty {
                Text("Murmel found nothing about that.").font(Theme.body).foregroundStyle(.secondary)
            }
            ForEach(exchange.answer.points.indices, id: \.self) { index in
                let point = exchange.answer.points[index]
                VStack(alignment: .leading, spacing: 5) {
                    Text(point.text).font(Theme.body).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        ForEach(sources(point), id: \.self) { index in
                            let source = point.sources[index]
                            Button { open(source) } label: {
                                Label("\(source.title), \(source.date.formatted(.dateTime.day().month()))", systemImage: symbol(source.id)).lineLimit(1)
                                    .font(.system(size: 11.5)).padding(.horizontal, 7).frame(height: 21).background(Theme.soft, in: .capsule)
                            }
                            .buttonStyle(.plain).help("Show where this was said")
                        }
                    }
                }
            }
        }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
    }

    /// Two places of the same meeting need only one button.
    private func sources(_ point: Ask.Answer.Point) -> [Int] {
        var seen: Set<EntryID> = []
        return point.sources.indices.filter { seen.insert(point.sources[$0].id).inserted }
    }

    private func symbol(_ id: EntryID) -> String {
        switch id {
        case .meeting: "person.wave.2"
        case .dictation: "waveform"
        case .note: "note.text"
        }
    }
}
