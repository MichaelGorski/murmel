import MurmelCore
import SwiftUI

/// What happened on which day, and whatever still keeps Murmel from working.
struct HomePage: View {
    let model: AppModel
    /// Nil shows everything.
    @State private var kind: LibraryEntry.Kind?

    var body: some View {
        let entries = model.entries, shown = kind.map { kind in entries.filter { $0.kind == kind } } ?? entries
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "\(Self.greeting()), \(MeetingController.owner)") { Numbers(model: model, entries: entries) }
                MissingPermissions()
                Banner(id: "home", headline: "Say it, *anywhere*", text: "Hold \(model.preferences.dictationKey.symbol), speak and let go. Tap it once to speak hands-free. Your words appear where the cursor is, in every app, and nothing leaves this Mac.") {
                    Button("Shortcuts") { model.settings = .shortcuts }.buttonStyle(BannerButtonStyle())
                }
                if model.history.dictations.isEmpty { TryDictation(key: model.preferences.dictationKey) }
                NextMeeting(model: model)
                VStack(alignment: .leading, spacing: 0) {
                    Tabs(selection: $kind, items: [(nil, "All"), (.dictation, "Dictations"), (.meeting, "Meetings"), (.note, "Notes")])
                    if shown.isEmpty {
                        EmptyNote(title: "Nothing here yet", symbol: "tray", text: "Dictations, meetings and notes appear here by day.")
                    } else {
                        DayList(model: model, days: Day.group(shown))
                    }
                }
            }
            .pageWidth()
        }
    }

    static func greeting(at date: Date = .now) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }
}

private struct Numbers: View {
    let model: AppModel
    let entries: [LibraryEntry]

    var body: some View {
        let insights = model.insights
        Button { model.show(.insights) } label: {
            HStack(spacing: 16) {
                if insights.streak > 0 { number(insights.streak, insights.streak == 1 ? "day" : "days in a row", "flame") }
                if insights.words > 0 { number(insights.words, "words", "waveform") }
                if let speed = insights.wordsPerMinute { number(speed, "per minute", "gauge.with.needle") }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).help("Show the insights")
    }

    private func number(_ value: Int, _ name: String, _ symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(value.formatted()).font(.system(size: 13, weight: .semibold).monospacedDigit())
            Text(name).font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Appears only while something is missing.
struct MissingPermissions: View {
    @State private var missing = Permission.missing

    var body: some View {
        VStack(spacing: 0) {
            if !missing.isEmpty {
                VStack(spacing: 0) {
                    ForEach(missing) { permission in
                        if permission != missing.first { Theme.line.frame(height: 1).padding(.leading, 46) }
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.orange).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(permission.title) is not allowed yet").font(.system(size: 13.5, weight: .medium))
                                Text(permission.reason).font(.system(size: 12.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Allow…") { Task { await permission.request() } }.buttonStyle(.ink)
                        }
                        .padding(EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 14))
                    }
                }
                .card()
            }
        }
        .watchesPermissions($missing) { Permission.missing }
    }
}

/// The first dictation, right here.
struct TryDictation: View {
    let key: DictationKey
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try your first dictation").font(.system(size: 15, weight: .semibold))
            Text("Click into the field, hold \(key.symbol), say a sentence and let go.").font(Theme.body).foregroundStyle(.secondary)
            TextField("Your words appear here", text: $text, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(2...6).focused($isFocused)
                .padding(12)
                .background(Theme.page, in: .rect(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(isFocused ? Theme.accent : Theme.line) }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// The next event of the calendar, when it is close.
private struct NextMeeting: View {
    let model: AppModel

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let event = model.calendar.upcoming.first(where: { $0.end > context.date }), event.start.timeIntervalSince(context.date) < 8 * 3_600 {
                UpcomingRow(model: model, event: event, now: context.date).padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 12)).card()
            }
        }
    }
}

struct UpcomingRow: View {
    let model: AppModel
    let event: UpcomingEvent
    let now: Date

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar").foregroundStyle(Theme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title.isEmpty ? "Event" : event.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Text(details).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let link = event.link { Button("Join") { NSWorkspace.shared.open(link) }.buttonStyle(.soft) }
            if event.start.timeIntervalSince(now) < 900, model.meetings.recording == nil {
                Button("Take Notes") { Task { await model.meetings.start() } }.buttonStyle(.ink)
            }
        }
    }

    private var details: String {
        let day = Calendar.current.isDateInToday(event.start) ? "" : event.start.formatted(.dateTime.weekday(.wide)) + ", "
        let time = "\(day)\(event.start.formatted(date: .omitted, time: .shortened)) to \(event.end.formatted(date: .omitted, time: .shortened))"
        let near = event.start.timeIntervalSince(now) < 3_600 ? "\(event.distance(at: now)) · " : ""
        return near + time + (event.attendees.isEmpty ? "" : " · " + event.attendees.prefix(3).formatted() + (event.attendees.count > 3 ? " …" : ""))
    }
}
