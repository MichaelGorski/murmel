import Foundation
import Testing
@testable import MurmelCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    calendar.firstWeekday = 2
    return calendar
}()
/// Saturday, 26 December 2026, 12:00 in Berlin.
private let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!

private func said(_ days: Int, _ words: Int, seconds: Double? = nil, app: String = "com.apple.mail", edits: Int = 0) -> Dictation {
    Dictation(
        date: calendar.date(byAdding: .day, value: -days, to: now)!, app: "App", bundle: app, raw: "", text: Array(repeating: "Wort", count: words).joined(separator: " "),
        seconds: seconds, edits: edits)
}
private func met(_ days: Int, hours: Double, _ people: [String] = [], project: UUID? = nil) -> Insights.Meeting {
    .init(start: calendar.date(byAdding: .day, value: -days, to: now)!, seconds: hours * 3600, people: people, project: project)
}
private func insights(_ dictations: [Dictation] = [], _ meetings: [Insights.Meeting] = []) -> Insights {
    Insights(dictations: dictations, meetings: meetings, now: now, calendar: calendar)
}

@Test func streaksCountDaysInARow() {
    #expect(insights().streak == 0 && insights().longestStreak == 0)
    #expect(insights([said(0, 5), said(1, 5), said(3, 5)]).streak == 2)
    #expect(insights([said(1, 5), said(2, 5)]).streak == 2)  // today is not over yet
    #expect(insights([said(2, 5), said(3, 5), said(4, 5), said(9, 1)]).streak == 0)
    #expect(insights([said(2, 5), said(3, 5), said(4, 5), said(9, 1)]).longestStreak == 3)
    #expect(insights([said(0, 5)], [met(1, hours: 1)]).streak == 2)  // meetings count
}

@Test func cancelledDictationsAreNoActivity() {
    let cancelled = Dictation(date: now, app: nil, raw: "", text: "", state: .cancelled)
    #expect(insights([cancelled]).streak == 0)
    #expect(insights([cancelled]).dictationCount == 0)
}

@Test func speedIsMeasuredOnlyWhereTheTimeIsKnown() {
    #expect(insights([said(0, 100)]).wordsPerMinute == nil)
    #expect(insights([said(0, 100, seconds: 60), said(1, 50, seconds: 15), said(2, 900)]).wordsPerMinute == 120)
    // Two words say nothing about the speed.
    #expect(insights([said(0, 2, seconds: 0.4)]).wordsPerMinute == nil)
}

@Test func wordsAreComparedWithTheSamePartOfLastMonth() {
    // 26 November is the same day of last month, 28 November comes later in the month.
    let result = insights([said(0, 300), said(1, 100), said(31, 200), said(28, 5_000)])
    #expect(result.words == 5_600)
    #expect(result.wordsThisMonth == 400)
    #expect(result.wordsSameTimeLastMonth == 200)
    #expect(result.monthlyChange == 1.0)
    #expect(insights([said(0, 10)]).monthlyChange == nil)
}

@Test func theDayGridHasWholeWeeksUpToToday() throws {
    let weeks = insights([said(0, 300), said(1, 20), said(1, 30)]).weeks(15)
    #expect(weeks.count == 15)
    #expect(weeks.dropLast().allSatisfy { $0.count == 7 })
    let last = try #require(weeks.last)
    #expect(last.count == 6)  // Monday to Saturday
    #expect(last[5].words == 300 && last[4].words == 50)
    #expect(last[5].isToday && !last[4].isToday)
    #expect(calendar.component(.weekday, from: weeks[0][0].date) == 2)
}

@Test func appsAreRankedByWords() {
    let result = insights([said(0, 10, app: "a"), said(0, 60, app: "com.apple.mail"), said(1, 30, app: "a")])
    #expect(result.apps.map(\.bundle) == ["com.apple.mail", "a"])
    #expect(result.apps.map(\.words) == [60, 40])
    #expect(result.apps.map(\.dictations) == [1, 2])
    #expect(result.groups.map(\.group) == [.email, .other])
}

@Test func meetingsAreCountedByProjectAndPerson() {
    let website = UUID()
    let result = insights([], [met(0, hours: 2, ["Anna", "Jonas"], project: website), met(1, hours: 1, ["Anna"]), met(40, hours: 3, ["Petra"], project: website)])
    let hour: TimeInterval = 3600
    #expect(result.meetingSeconds == 6 * hour)
    #expect(result.meetingCount == 3)
    #expect(result.people.map(\.name) == ["Petra", "Anna", "Jonas"])
    let times: [TimeInterval] = [3 * hour, 3 * hour, 2 * hour]
    #expect(result.people.map(\.seconds) == times)
    let weeks = result.meetingWeeks(4)
    #expect(weeks.count == 4)
    let last: [UUID?: TimeInterval] = [website: 2 * hour, nil: hour]
    #expect(weeks[3].seconds == last)
    #expect(weeks[0].seconds.isEmpty)
}

@Test func oldEntriesWithoutABundleBelongToTheirApp() {
    let old = Dictation(date: now, app: "App", raw: "", text: "Zwei Wörter")
    #expect(insights([said(1, 5), old]).apps.map(\.words) == [7] && insights([said(1, 5), old]).groups.map(\.group) == [.email])
    #expect(insights([old]).apps.map(\.name) == ["App"])
}

@Test func onlySpokenWordsCount() {
    let command = Dictation(date: now, app: nil, raw: "Schreib eine Mail an den Vermieter", text: String(repeating: "Wort ", count: 200), seconds: 3, isCommand: true)
    #expect(insights([command]).words == 6 && insights([command]).wordsPerMinute == 120)
}
