import EventKit

/// Title and attendees of the event that is happening now. Works only after the user allowed it.
enum MeetingCalendar {
    static var isAllowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    static func currentEvent(at now: Date = .now) async -> (title: String, attendees: [String])? {
        guard isAllowed else { return nil }
        return await Task.detached {
            let store = EKEventStore()
            let search = store.predicateForEvents(
                withStart: now.addingTimeInterval(-12 * 3600), end: now.addingTimeInterval(15 * 60), calendars: nil)
            // People join a little early, so the event may start in a few minutes.
            let events = store.events(matching: search).filter {
                !$0.isAllDay && $0.status != .canceled && $0.endDate > now && $0.startDate < now.addingTimeInterval(10 * 60)
            }
            guard let event = events.min(by: { abs($0.startDate.timeIntervalSince(now)) < abs($1.startDate.timeIntervalSince(now)) })
            else { return nil }
            let names = (event.attendees ?? []).filter { !$0.isCurrentUser && $0.participantType == .person }.compactMap(\.name)
            return (event.title ?? "", names)
        }.value
    }
}
