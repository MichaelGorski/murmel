import Charts
import MurmelCore
import SwiftUI

/// Numbers about dictations and meetings.
struct InsightsPage: View {
    let model: AppModel

    var body: some View {
        let insights = model.insights
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(title: "Insights")
                if insights.dictationCount == 0, insights.meetingCount == 0 {
                    EmptyNote(title: "Nothing to count yet", symbol: "chart.bar", text: "After your first dictation or meeting, this page shows how much you speak, where, and with whom.") {
                        Button("Start on Home") { model.show(.home) }.buttonStyle(.ink)
                    }
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        StreakCard(insights: insights)
                        VStack(spacing: 14) {
                            NumberCard(title: "Words dictated", value: insights.words.formatted(), detail: Comparison.of(words: insights.words), change: insights.monthlyChange, picture: "text.quote")
                            NumberCard(
                                title: "In meetings", value: MeetingInfo.hours(insights.meetingSeconds), detail: insights.meetingCount == 1 ? "1 meeting" : "\(insights.meetingCount) meetings",
                                picture: "person.wave.2")
                        }
                        SpeedCard(insights: insights).frame(width: 214)
                    }
                    .frame(height: 296)
                    HStack(alignment: .top, spacing: 14) {
                        AppsCard(insights: insights)
                        EffortCard(insights: insights).frame(width: 300)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Text("Meetings").font(.system(size: 15, weight: .semibold)).padding(.top, 6)
                    HStack(alignment: .top, spacing: 14) {
                        MeetingsCard(model: model, insights: insights)
                        PeopleCard(insights: insights).frame(width: 300)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .pageWidth()
        }
    }
}

extension MeetingInfo {
    static func hours(_ seconds: TimeInterval) -> String {
        seconds < 3_600 ? "\(Int((seconds / 60).rounded())) min" : "\((seconds / 3_600).formatted(.number.precision(.fractionLength(0...1)))) h"
    }
}

/// Makes a large number of words easier to imagine.
enum Comparison {
    static func of(words: Int) -> String {
        switch words {
        case ..<500: "The first page is on its way"
        case ..<5_000: "About \(max(1, (words + 125) / 250)) pages of a book"
        case ..<40_000: "\(max(1, Int((Double(words) / 7_500).rounded()))) \(words < 11_250 ? "chapter" : "chapters") of a novel"
        case ..<120_000: "A short novel"
        default: "\(words / 60_000) novels"
        }
    }
}

private struct CardTitle: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 13, weight: .medium)) }
}

private struct StreakCard: View {
    let insights: Insights
    @State private var hovered: Insights.Day?
    private static let cell: CGFloat = 13

    var body: some View {
        let weeks = insights.weeks(16), most = weeks.joined().map(\.words).max() ?? 0
        VStack(alignment: .leading, spacing: 4) {
            CardTitle(text: "Streak")
            Text(insights.streak == 1 ? "1 day" : "\(insights.streak) days").font(.system(size: 27, weight: .semibold))
                .foregroundStyle(insights.streak == 0 ? .secondary : .primary)
            Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
            Spacer(minLength: 10)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(weeks.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(month(weeks, index)).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize().frame(width: Self.cell, height: 12, alignment: .leading)
                        ForEach(0..<7, id: \.self) { day in
                            if weeks[index].indices.contains(day) { cell(weeks[index][day], most) } else { Color.clear.frame(width: Self.cell, height: Self.cell) }
                        }
                    }
                }
            }
            Text(hovered.map(text) ?? "Stronger colour: more words. Dot: only meetings.").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 5)
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
    }

    private var detail: String {
        if insights.streak == 0, let last = insights.lastDay { return "Last on \(last.formatted(.dateTime.weekday(.wide))). Start again today" }
        return "Longest: \(insights.longestStreak == 1 ? "1 day" : "\(insights.longestStreak) days")"
    }

    /// The name of a month stands above the first week that begins in it.
    private func month(_ weeks: [[Insights.Day]], _ index: Int) -> String {
        guard let day = weeks[index].first?.date else { return "" }
        let calendar = Calendar.current
        if index > 0, let before = weeks[index - 1].first?.date, calendar.isDate(day, equalTo: before, toGranularity: .month) { return "" }
        // Two names side by side would run into each other.
        if index == 0, weeks.count > 2, let later = weeks[2].first?.date, !calendar.isDate(day, equalTo: later, toGranularity: .month) { return "" }
        return day.formatted(.dateTime.month(.abbreviated))
    }

    private func cell(_ day: Insights.Day, _ most: Int) -> some View {
        let step = day.words == 0 ? 0 : 1 + min(3, day.words * 4 / max(1, most + 1))
        return RoundedRectangle(cornerRadius: 3.5).fill(Theme.steps[step]).frame(width: Self.cell, height: Self.cell)
            .overlay { if day.words == 0, day.meetings > 0 { Circle().fill(Theme.steps[3]).frame(width: 5, height: 5) } }
            .overlay { if day.isToday { RoundedRectangle(cornerRadius: 3.5).strokeBorder(Theme.accent, lineWidth: 1.5) } }
            .onHover { if $0 { hovered = day } else if hovered?.id == day.id { hovered = nil } }
            .accessibilityLabel(text(day))
    }

    private func text(_ day: Insights.Day) -> String {
        var parts = [day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)), day.words == 1 ? "1 word" : "\(day.words.formatted()) words"]
        if day.meetings > 0 { parts.append(day.meetings == 1 ? "1 meeting" : "\(day.meetings) meetings") }
        return parts.joined(separator: " · ")
    }
}

private struct NumberCard: View {
    let title: String
    let value: String
    let detail: String
    var change: Double?
    let picture: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardTitle(text: title)
            Text(value).font(.system(size: 27, weight: .semibold))
            Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
            if let change {
                Label("\(change.formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()))) against last month", systemImage: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.top, 2)
            }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .bottomTrailing) {
            Marble(hue: 0.35).frame(width: 66, height: 66)
                .overlay { Image(systemName: picture).font(.system(size: 20, weight: .medium)).foregroundStyle(.white.opacity(0.92)) }
                .offset(x: 8, y: 10).accessibilityHidden(true)
        }
        .card().clipShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

private struct SpeedCard: View {
    let insights: Insights
    /// Typing is about 40 words per minute for most people.
    private static let typing = 40, fastest = 200.0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardTitle(text: "Speed")
            Spacer()
            ZStack {
                arc(1).stroke(.white.opacity(0.14), style: .init(lineWidth: 15, lineCap: .round))
                if let speed = insights.wordsPerMinute {
                    arc(min(1, Double(speed) / Self.fastest)).stroke(Theme.aqua, style: .init(lineWidth: 15, lineCap: .round))
                    VStack(spacing: 2) {
                        Text("\(speed)").font(.system(size: 34, weight: .semibold))
                        Text("words per minute").font(.system(size: 12)).opacity(0.75)
                    }
                    .offset(y: 22)
                } else {
                    Text("After a few\nmore sentences").font(.system(size: 12.5)).multilineTextAlignment(.center).opacity(0.75).offset(y: 22)
                }
            }
            .frame(height: 104).padding(.horizontal, 4)
            Spacer()
            if let speed = insights.wordsPerMinute, speed > Self.typing {
                Text("\((Double(speed) / Double(Self.typing)).formatted(.number.precision(.fractionLength(1)))) times as fast as typing").font(.system(size: 12.5)).opacity(0.85)
            }
        }
        .foregroundStyle(.white)
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LinearGradient(colors: [Theme.navy, Theme.navy.mix(with: Theme.teal, by: 0.45)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func arc(_ share: Double) -> some Shape { Arc(share: share) }

    private struct Arc: Shape {
        let share: Double
        func path(in rect: CGRect) -> Path {
            Path { $0.addArc(center: CGPoint(x: rect.midX, y: rect.maxY - 8), radius: min(rect.width / 2, rect.height) - 9, startAngle: .degrees(180), endAngle: .degrees(180 + 180 * share), clockwise: false) }
        }
    }
}

/// A name, a bar and a number.
private struct BarRow<Icon: View>: View {
    let name: String
    let share: Double
    let value: String
    var help = ""
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 20, height: 20)
            Text(name).font(.system(size: 13)).lineLimit(1).frame(width: 110, alignment: .leading)
            GeometryReader { proxy in
                UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4).fill(Theme.steps[3]).frame(width: max(3, proxy.size.width * share))
            }
            .frame(height: 9)
            Text(value).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 44, alignment: .trailing)
        }
        .frame(height: 27).help(help)
        .accessibilityElement(children: .combine)
    }
}

private struct AppsCard: View {
    let insights: Insights

    var body: some View {
        let apps = insights.apps.prefix(6), most = max(1, apps.first?.words ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                CardTitle(text: "Where you dictate")
                Spacer()
                Text("Words").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            if apps.isEmpty { Text("No dictations yet.").font(Theme.body).foregroundStyle(.secondary) }
            VStack(spacing: 2) {
                ForEach(apps) { app in
                    BarRow(name: app.name, share: Double(app.words) / Double(most), value: app.words.formatted(), help: app.dictations == 1 ? "1 dictation" : "\(app.dictations) dictations") {
                        AppIcon(bundle: app.bundle)
                    }
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, minHeight: 190, maxHeight: .infinity, alignment: .topLeading).card()
    }
}

struct AppIcon: View {
    let bundle: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
        } else {
            Image(systemName: "app.dashed").foregroundStyle(.secondary)
        }
    }
}

private struct EffortCard: View {
    let insights: Insights

    var body: some View {
        // Typing the same words at 40 a minute, less the time it took to say them.
        let minutes = insights.wordsPerMinute.map { max(0, Double(insights.words) / 40 - Double(insights.words) / Double(max(1, $0))) } ?? 0
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "Work Murmel did for you")
            line("Words cleaned up", insights.edits.formatted(), "wand.and.sparkles")
            line("Time saved against typing", MeetingInfo.hours(minutes * 60), "clock")
            line("Dictations", insights.dictationCount.formatted(), "waveform")
        }
        .padding(18).frame(maxWidth: .infinity, minHeight: 190, maxHeight: .infinity, alignment: .topLeading).card()
    }

    private func line(_ name: String, _ value: String, _ symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 20).accessibilityHidden(true)
            Text(name).font(.system(size: 13))
            Spacer()
            Text(value).font(.system(size: 13, weight: .semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }
}

/// Hours in meetings by week, in the colours of the projects.
private struct MeetingsCard: View {
    let model: AppModel
    let insights: Insights
    @State private var selected: Date?

    private struct Piece: Identifiable {
        let week: Date
        let name: String
        let seconds: TimeInterval
        var id: String { "\(week) \(name)" }
    }
    private static let none = "No project"

    var body: some View {
        let weeks = insights.meetingWeeks(10)
        // Neighbours in this order can be told apart with every kind of colour vision.
        let order: [Project.Color] = [.blue, .orange, .teal, .yellow, .pink, .green, .purple, .red]
        let projects = model.projects.all.filter { project in weeks.contains { $0.seconds[project.id] != nil } }
            .sorted { order.firstIndex(of: $0.color)! < order.firstIndex(of: $1.color)! }
        let hasOthers = weeks.contains { week in week.seconds.keys.contains { id in !projects.contains { $0.id == id } } }
        let pieces = weeks.flatMap { week in
            projects.compactMap { project in week.seconds[project.id].map { Piece(week: week.start, name: project.name, seconds: $0) } }
                + [Piece(week: week.start, name: Self.none, seconds: week.seconds.filter { entry in !projects.contains { $0.id == entry.key } }.values.reduce(0, +))].filter { $0.seconds > 0 }
        }
        let names = projects.map(\.name) + (hasOthers ? [Self.none] : []), colors = projects.map(\.color.color) + (hasOthers ? [Theme.ink.opacity(0.28)] : [])
        let hovered = selected.flatMap { date in weeks.last { $0.start <= date } }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardTitle(text: "Hours by week")
                Spacer()
                if let hovered { Text(text(hovered, projects)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
            }
            if pieces.isEmpty {
                Text("No meetings in the last ten weeks.").font(Theme.body).foregroundStyle(.secondary)
            } else {
                Chart(pieces) { piece in
                    BarMark(x: .value("Week", piece.week, unit: .weekOfYear), y: .value("Hours", piece.seconds / 3_600), width: .fixed(20))
                        .foregroundStyle(by: .value("Project", piece.name))
                        .cornerRadius(3)
                        .opacity(hovered == nil || hovered?.start == piece.week ? 1 : 0.45)
                }
                .chartForegroundStyleScale(domain: names, range: colors)
                .chartXSelection(value: $selected)
                .chartXScale(domain: weeks[0].start...weeks[9].start.addingTimeInterval(7 * 86_400))
                .chartXAxis {
                    AxisMarks(values: weeks.enumerated().filter { $0.offset % 3 == 0 }.map(\.element.start)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Theme.line)
                        AxisValueLabel { if let hours = value.as(Double.self) { Text("\(hours.formatted(.number.precision(.fractionLength(0...1)))) h") } }
                    }
                }
                .chartLegend(names.count > 1 ? .visible : .hidden)
                .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
                .frame(height: 190)
            }
        }
        .padding(18).frame(maxWidth: .infinity, minHeight: 262, maxHeight: .infinity, alignment: .topLeading).card()
    }

    private func text(_ week: Insights.Week, _ projects: [Project]) -> String {
        let all = week.seconds.values.reduce(0, +)
        let parts = projects.compactMap { project in week.seconds[project.id].map { "\(project.name) \(MeetingInfo.hours($0))" } }
        return "Week of \(week.start.formatted(.dateTime.day().month(.abbreviated))): \(MeetingInfo.hours(all))" + (parts.isEmpty ? "" : " · " + parts.joined(separator: " · "))
    }
}

private struct PeopleCard: View {
    let insights: Insights

    var body: some View {
        let people = insights.people.prefix(7)
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "People you talk to")
            if people.isEmpty { Text("Give the voices in a meeting their names, and they appear here.").font(Theme.body).foregroundStyle(.secondary) }
            ForEach(people) { person in
                HStack(spacing: 10) {
                    Text(person.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()).font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26).background(Theme.soft, in: .circle).accessibilityHidden(true)
                    Text(person.name).font(.system(size: 13)).lineLimit(1)
                    Spacer()
                    Text(MeetingInfo.hours(person.seconds)).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(.secondary)
                        .help(person.meetings == 1 ? "1 meeting" : "\(person.meetings) meetings")
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(18).frame(maxWidth: .infinity, minHeight: 262, maxHeight: .infinity, alignment: .topLeading).card()
    }
}
