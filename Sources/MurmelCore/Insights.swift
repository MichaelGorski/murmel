import Foundation

/// Numbers about everything in the library.
public struct Insights: Sendable {
    public struct Meeting: Sendable {
        public let start: Date
        public let seconds: TimeInterval
        /// The others, by name.
        public let people: [String]
        public let project: UUID?

        public init(start: Date, seconds: TimeInterval, people: [String], project: UUID?) {
            self.start = start
            self.seconds = seconds
            self.people = people
            self.project = project
        }
    }
    public struct Day: Sendable, Identifiable {
        public let date: Date
        public let words: Int
        public let meetings: Int
        public let isToday: Bool
        public var id: Date { date }
    }
    public struct AppUse: Sendable, Identifiable {
        public let bundle: String
        public let name: String
        public let words: Int
        public let dictations: Int
        public var id: String { bundle }
    }
    public struct GroupUse: Sendable, Identifiable {
        public let group: AppGroup
        public let words: Int
        public var id: AppGroup { group }
    }
    public struct Person: Sendable, Identifiable {
        public let name: String
        public let seconds: TimeInterval
        public let meetings: Int
        public var id: String { name }
    }
    public struct Week: Sendable, Identifiable {
        public let start: Date
        /// By project; nil for meetings without one.
        public let seconds: [UUID?: TimeInterval]
        public var id: Date { start }
    }

    public let dictationCount: Int
    public let words: Int
    /// Words Murmel corrected.
    public let edits: Int
    public let wordsThisMonth: Int
    public let wordsSameTimeLastMonth: Int
    /// Nil until enough dictations with a known length are there.
    public let wordsPerMinute: Int?
    public let streak: Int
    public let longestStreak: Int
    /// The last day with a dictation or a meeting.
    public let lastDay: Date?
    /// The most used first.
    public let apps: [AppUse]
    public let groups: [GroupUse]
    public let meetingCount: Int
    public let meetingSeconds: TimeInterval
    /// The ones with the most time first.
    public let people: [Person]

    private let days: [Date: (words: Int, meetings: Int)]
    private let meetings: [Meeting]
    private let now: Date
    private let calendar: Calendar

    /// `group` sorts apps the way the user set it up.
    public init(
        dictations: [Dictation], meetings: [Meeting], now: Date = .now, calendar: Calendar = .current,
        group: (String?) -> AppGroup = AppGroup.of
    ) {
        let counted = dictations.compactMap { dictation in dictation.state == nil && dictation.wordCount > 0 ? (dictation, dictation.wordCount) : nil }
        dictationCount = counted.count
        words = counted.reduce(0) { $0 + $1.1 }
        edits = counted.reduce(0) { $0 + ($1.0.edits ?? 0) }

        let month = calendar.dateInterval(of: .month, for: now)!.start
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: month)!, sameTime = calendar.date(byAdding: .month, value: -1, to: now)!
        wordsThisMonth = counted.reduce(0) { $1.0.date >= month ? $0 + $1.1 : $0 }
        wordsSameTimeLastMonth = counted.reduce(0) { $1.0.date >= lastMonth && $1.0.date <= sameTime ? $0 + $1.1 : $0 }

        // The latest ones, because somebody may become faster. Very short ones say nothing.
        let timed = counted.filter { ($0.0.seconds ?? 0) > 1 && $0.1 >= 5 }.sorted { $0.0.date > $1.0.date }.prefix(200)
        let seconds = timed.reduce(0) { $0 + $1.0.seconds! }
        wordsPerMinute = seconds > 0 ? Int((Double(timed.reduce(0) { $0 + $1.1 }) / seconds * 60).rounded()) : nil

        var days: [Date: (words: Int, meetings: Int)] = [:]
        for (dictation, count) in counted { days[calendar.startOfDay(for: dictation.date), default: (0, 0)].words += count }
        for meeting in meetings { days[calendar.startOfDay(for: meeting.start), default: (0, 0)].meetings += 1 }
        func before(_ day: Date) -> Date { calendar.date(byAdding: .day, value: -1, to: day)! }
        func length(endingOn day: Date) -> Int {
            var day = day, count = 0
            while days[day] != nil { count += 1; day = before(day) }
            return count
        }
        // Today counts only once something happened, and does not end a streak before it is over.
        let today = calendar.startOfDay(for: now)
        streak = length(endingOn: days[today] == nil ? before(today) : today)
        longestStreak = days.keys.filter { days[calendar.date(byAdding: .day, value: 1, to: $0)!] == nil }.map(length).max() ?? 0
        lastDay = days.keys.max()

        var apps: [String: (name: String, words: Int, count: Int)] = [:], groups: [AppGroup: Int] = [:]
        // The first version of Murmel kept only the name of the app.
        let bundles = Dictionary(counted.compactMap { entry in entry.0.app.flatMap { app in entry.0.bundle.map { (app, $0) } } }, uniquingKeysWith: { first, _ in first })
        for (dictation, count) in counted {
            let known = dictation.bundle ?? dictation.app.flatMap { bundles[$0] }
            groups[group(known), default: 0] += count
            guard let bundle = known ?? dictation.app else { continue }
            let old = apps[bundle] ?? (dictation.app ?? bundle, 0, 0)
            apps[bundle] = (old.name, old.words + count, old.count + 1)
        }
        self.apps = apps.map { AppUse(bundle: $0, name: $1.name, words: $1.words, dictations: $1.count) }.sorted { ($0.words, $1.name) > ($1.words, $0.name) }
        self.groups = groups.map { GroupUse(group: $0, words: $1) }.sorted { ($0.words, $1.group.rawValue) > ($1.words, $0.group.rawValue) }

        meetingCount = meetings.count
        meetingSeconds = meetings.reduce(0) { $0 + $1.seconds }
        var people: [String: (seconds: TimeInterval, count: Int)] = [:]
        for meeting in meetings {
            for name in Set(meeting.people) {
                let old = people[name] ?? (0, 0)
                people[name] = (old.seconds + meeting.seconds, old.count + 1)
            }
        }
        // With the same time, the one with fewer meetings had the longer ones; then by name.
        self.people = people.map { Person(name: $0, seconds: $1.seconds, meetings: $1.count) }
            .sorted { ($0.seconds, $1.meetings, $1.name) > ($1.seconds, $0.meetings, $0.name) }
        self.days = days
        self.meetings = meetings
        self.now = now
        self.calendar = calendar
    }

    /// The change against the same part of last month: 1 is twice as much. Nil without words then.
    public var monthlyChange: Double? {
        wordsSameTimeLastMonth > 0 ? Double(wordsThisMonth) / Double(wordsSameTimeLastMonth) - 1 : nil
    }

    /// The last weeks, the oldest first; the current one ends today.
    public func weeks(_ count: Int) -> [[Day]] {
        let today = calendar.startOfDay(for: now), start = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        return (0..<count).map { week in
            (0..<7).compactMap { day in
                let date = calendar.date(byAdding: .day, value: (week - count + 1) * 7 + day, to: start)!
                guard date <= today else { return nil }
                return Day(date: date, words: days[date]?.words ?? 0, meetings: days[date]?.meetings ?? 0, isToday: date == today)
            }
        }
    }

    /// Meeting time by project in the last weeks, the oldest first.
    public func meetingWeeks(_ count: Int) -> [Week] {
        let start = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        return (0..<count).map { week in
            let first = calendar.date(byAdding: .weekOfYear, value: week - count + 1, to: start)!
            let end = calendar.date(byAdding: .weekOfYear, value: 1, to: first)!
            var seconds: [UUID?: TimeInterval] = [:]
            for meeting in meetings where meeting.start >= first && meeting.start < end { seconds[meeting.project, default: 0] += meeting.seconds }
            return Week(start: first, seconds: seconds)
        }
    }
}
