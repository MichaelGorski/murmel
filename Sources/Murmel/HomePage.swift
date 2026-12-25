import MurmelCore
import SwiftUI

/// What happened on which day, and whatever still keeps Murmel from working.
struct HomePage: View {
    let model: AppModel

    var body: some View {
        let entries = model.entries
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Self.greeting()), \(MeetingController.owner)").font(Theme.title)
                    Spacer()
                    if !entries.isEmpty { Numbers(entries: entries) }
                }
                MissingPermissions()
                if !entries.contains(where: { if case .dictation = $0 { true } else { false } }) { TryDictation() }
                DayList(model: model, days: Day.group(entries))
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
    let entries: [LibraryEntry]

    var body: some View {
        let words = entries.reduce(0) { sum, entry in
            if case .dictation(let dictation) = entry { sum + dictation.text.split(whereSeparator: \.isWhitespace).count } else { sum }
        }
        let meetings = entries.count { if case .meeting = $0 { true } else { false } }
        HStack(spacing: 18) {
            number(Self.streak(entries.map(\.date)), "day streak")
            if words > 0 { number(words, "words dictated") }
            if meetings > 0 { number(meetings, meetings == 1 ? "meeting" : "meetings") }
        }
    }

    private func number(_ value: Int, _ name: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value.formatted()).font(.title3.weight(.semibold).monospacedDigit())
            Text(name).font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// Days in a row with at least one entry. Today counts only once something happened.
    static func streak(_ dates: [Date], now: Date = .now) -> Int {
        let calendar = Calendar.current
        let days = Set(dates.map(calendar.startOfDay))
        var day = calendar.startOfDay(for: now), count = 0
        if !days.contains(day) { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        while days.contains(day) {
            count += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }
}

/// Appears only while something is missing.
private struct MissingPermissions: View {
    @State private var missing = Permission.missing

    var body: some View {
        VStack(spacing: 0) {
            ForEach(missing) { permission in
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(permission.title) is not allowed yet").fontWeight(.medium)
                        Text(permission.reason).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Allow…") { Task { await permission.request() } }
                }
                .padding(EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 14))
                if permission != missing.last { Divider().padding(.leading, 44) }
            }
        }
        .frame(maxWidth: .infinity)
        .card()
        .opacity(missing.isEmpty ? 0 : 1)
        .frame(height: missing.isEmpty ? 0 : nil)
        .task {
            // macOS sends no notification when a permission changes.
            while !Task.isCancelled {
                missing = Permission.missing
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// The first dictation, right here.
struct TryDictation: View {
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try your first dictation").font(.title3.weight(.semibold))
            Text("Click into the field, hold the right ⌥ key, say a sentence and let go. It works the same in every other app.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Your words appear here", text: $text, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(2...6).focused($isFocused)
                .padding(12)
                .background(Theme.page, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.line)) }
        }
        .padding(20)
        .frame(maxWidth: Theme.width, alignment: .leading)
        .card()
    }
}
