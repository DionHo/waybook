import Foundation
import WaybookKit

/// Meetings from the iPhone's calendars become descriptions (SPEC 7.2), like those the PC
/// companion sends, and padding breaks wrap around them (6.2).
extension AppModel {
    private var meetingLanguage: String {
        MeetingNotes.language(code: Locale.current.language.languageCode?.identifier)
    }

    /// Past meetings of the chosen calendars, once each, from the first recorded day on and
    /// at most 62 days back (as on the PC). Returns whether notes were added.
    @discardableResult
    func importMeetings() -> Bool {
        guard !isDemo, !settings.calendarIDs.isEmpty, calendars.hasAccess else { return false }
        let first = store.events.map(\.date).min() ?? now
        let since = max(calendar.startOfDay(calendar.dayKey(first)), now.addingTimeInterval(-62 * 86_400))
        guard since < now else { return false }
        let meetings = calendars.meetings(in: DateInterval(start: since, end: now), calendarIDs: settings.calendarIDs)
        let (fresh, handled) = MeetingNotes.fresh(meetings, existing: store.notes, handled: Set(settings.calendarHandled.keys),
                                                  now: now, language: meetingLanguage, calendar: calendar)
        guard !handled.isEmpty else { return false }
        for note in fresh { try? store.upsert(note: note) }
        let cutoff = now.addingTimeInterval(-120 * 86_400)
        settings.calendarHandled = settings.calendarHandled.merging(handled) { old, _ in old }.filter { $0.value > cutoff }
        return !fresh.isEmpty
    }

    func setCalendars(_ ids: [String]) {
        settings.calendarIDs = ids
        if importMeetings() { rebuild() }
    }

    /// Today's meetings of the chosen calendars, to see what the calendar shares.
    func meetingsToday() -> [CalendarMeeting] {
        calendars.meetings(in: calendar.dayInterval(containing: now), calendarIDs: settings.calendarIDs)
    }

    /// Meeting time from both calendars' descriptions, for the employer version.
    var meetingIntervals: [DateInterval] {
        store.notes.compactMap { MeetingNotes.interval(of: $0, calendar: calendar) }
    }
}
