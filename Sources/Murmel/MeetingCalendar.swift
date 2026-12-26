import EventKit
import Foundation

/// An event of the user's calendar. Works only after the user allowed it.
struct UpcomingEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let attendees: [String]
    /// The address of the video call.
    let link: URL?

    /// "in 12 min", "now"
    func distance(at now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        return minutes < 600 ? "in \(minutes / 60) h \(minutes % 60 == 0 ? "" : "\(minutes % 60) min")".trimmingCharacters(in: .whitespaces) : start.formatted(date: .omitted, time: .shortened)
    }

    /// Finds the address of a call in the texts of an event.
    static func link(in texts: [String?]) -> URL? {
        for case let text? in texts {
            let match = text.firstMatch(of: /https:\/\/(?:[\w.-]+\.)?(?:zoom\.us|zoom\.com|teams\.microsoft\.com|teams\.live\.com|meet\.google\.com|webex\.com|whereby\.com|meet\.jit\.si|facetime\.apple\.com|gotomeet\.me)\/[^\s<>"')\]]+/)
            if let match, let url = URL(string: String(match.output)) { return url }
        }
        return nil
    }
}

/// The next events, for the pages, the menu bar and the reminder.
@MainActor @Observable final class MeetingCalendar {
    private(set) var upcoming: [UpcomingEvent] = []
    private(set) var isAllowed = MeetingCalendar.isGranted
    /// Moves on every minute, for "in 12 min" in the menu bar.
    private(set) var now = Date.now
    @ObservationIgnored private var reminded: Set<String> = []

    nonisolated static var isGranted: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    init() {}
    /// For tests and pictures.
    init(upcoming: [UpcomingEvent], isAllowed: Bool) {
        self.upcoming = upcoming
        self.isAllowed = isAllowed
    }

    /// The next event within half an hour, or the one that began a moment ago.
    var next: UpcomingEvent? { upcoming.first { $0.start.timeIntervalSince(now) < 1_800 && $0.start.timeIntervalSince(now) > -300 } }

    func refresh() async {
        now = .now
        isAllowed = Self.isGranted
        guard isAllowed else { return upcoming = [] }
        upcoming = await Self.events(from: .now, to: .now.addingTimeInterval(3 * 86_400))
    }

    /// An event that begins within a minute, once.
    func due(at now: Date = .now) -> UpcomingEvent? {
        upcoming.first { event in
            let left = event.start.timeIntervalSince(now)
            return left < 60 && left > -120 && reminded.insert(event.id).inserted
        }
    }

    /// Title and attendees of the event that is happening now. People join a little early, so it may start in a few minutes.
    nonisolated static func currentEvent(at now: Date = .now) async -> UpcomingEvent? {
        guard isGranted else { return nil }
        return await events(from: now, to: now.addingTimeInterval(600)).min { abs($0.start.timeIntervalSince(now)) < abs($1.start.timeIntervalSince(now)) }
    }

    /// Not over yet, the first one first.
    private nonisolated static func events(from: Date, to: Date) async -> [UpcomingEvent] {
        await Task.detached {
            let store = EKEventStore()
            let search = store.predicateForEvents(withStart: from, end: to, calendars: nil)
            return store.events(matching: search).filter { event in
                !event.isAllDay && event.status != .canceled && event.endDate > from
                    && !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
            }.map { event in
                UpcomingEvent(
                    id: "\(event.calendarItemIdentifier) \(event.startDate.timeIntervalSince1970)", title: event.title ?? "", start: event.startDate, end: event.endDate,
                    attendees: (event.attendees ?? []).filter { !$0.isCurrentUser && $0.participantType == .person }.compactMap(\.name),
                    link: UpcomingEvent.link(in: [event.url?.absoluteString, event.location, event.notes]))
            }.sorted { $0.start < $1.start }
        }.value
    }
}
