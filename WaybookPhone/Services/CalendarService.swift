import EventKit
import Foundation
import WaybookKit

/// Meetings from the iPhone's calendars (SPEC 7.2), read-only and on the device. Work
/// calendars synced into Apple Calendar (an Exchange account, or Outlook's "Save calendars")
/// are readable unless the company keeps them from apps it didn't install.
@MainActor
final class CalendarService {
    let store = EKEventStore()

    var status: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }
    var hasAccess: Bool { status == .fullAccess }

    func requestAccess() async -> Bool {
        do {
            return try await store.requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    func calendars(_ ids: [String]) -> [EKCalendar] {
        ids.compactMap { store.calendar(withIdentifier: $0) }
    }

    func meetings(in interval: DateInterval, calendarIDs: [String]) -> [CalendarMeeting] {
        guard hasAccess else { return [] }
        let chosen = calendars(calendarIDs)
        guard !chosen.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: chosen)
        return store.events(matching: predicate).compactMap(Self.meeting).sorted { $0.start < $1.start }
    }

    /// As on the PC: all-day entries, free time, cancelled and declined meetings don't count.
    static func meeting(_ e: EKEvent) -> CalendarMeeting? {
        guard !e.isAllDay, e.availability != .free, e.status != .canceled,
              e.attendees?.first(where: { $0.isCurrentUser })?.participantStatus != .declined,
              let start = e.startDate, let end = e.endDate, end > start else { return nil }
        // The external id is the same on every device; each occurrence of a series has its own start.
        let key = e.calendarItemExternalIdentifier ?? e.calendarItemIdentifier
        return CalendarMeeting(id: "\(key)|\(Int(start.timeIntervalSince1970))", start: start, end: end,
                               title: e.title ?? "")
    }
}
