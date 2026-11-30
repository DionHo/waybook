import Foundation

/// A meeting from a calendar: the iPhone's (EventKit) or the PC's (SPEC 7.2).
public struct CalendarMeeting: Equatable, Identifiable, Sendable {
    /// The calendar's own id of the event plus its start, so each occurrence of a series is
    /// one meeting.
    public var id: String
    public var start: Date
    public var end: Date
    public var title: String

    public init(id: String, start: Date, end: Date, title: String) {
        self.id = id
        self.start = start
        self.end = end
        self.title = title
    }

    /// "cal" + a hash of the id: the same meeting always gives the same note.
    public var noteID: String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return "cal" + String(repeating: "0", count: 16 - hex.count) + hex
    }
}

/// Meetings kept as descriptions, the form the PC companion already sends:
/// "09:00–10:30 Title (Kalender)", written at the meeting's end, so the day view and the
/// reports read the range like any described time.
public enum MeetingNotes {
    public static func suffix(language: String) -> String { language == "de" ? "Kalender" : "calendar" }

    /// The note language for the phone's language code: German or else English, as on the PC.
    public static func language(code: String?) -> String { code == "de" ? "de" : "en" }

    public static func text(_ m: CalendarMeeting, language: String, calendar: WaybookCalendar) -> String {
        let title = m.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? (language == "de" ? "Termin" : "Meeting") : title
        return "\(hhmm(m.start, calendar))–\(hhmm(m.end, calendar)) \(name) (\(suffix(language: language)))"
    }

    public static func note(_ m: CalendarMeeting, language: String, calendar: WaybookCalendar) -> Note {
        Note(id: m.noteID, date: m.end, language: language, device: .phone,
             text: text(m, language: language, calendar: calendar), transcriptState: .done, confirmed: true)
    }

    /// Past meetings not handled before, as notes. A meeting already there as the same text
    /// at the same minute (it came from the PC) is only marked as handled. `handled` keeps
    /// deleted meeting notes from coming back.
    public static func fresh(_ meetings: [CalendarMeeting], existing: [Note], handled: Set<String>, now: Date,
                             language: String, calendar: WaybookCalendar) -> (notes: [Note], handled: [String: Date]) {
        var notes: [Note] = []
        var marked: [String: Date] = [:]
        let ids = Set(existing.map(\.id))
        for m in meetings where m.end <= now && m.end > m.start {
            let note = note(m, language: language, calendar: calendar)
            guard !handled.contains(note.id), marked[note.id] == nil else { continue }
            marked[note.id] = m.end
            if ids.contains(note.id) || existing.contains(where: { sameMinute($0.date, note.date) && $0.text == note.text }) {
                continue
            }
            notes.append(note)
        }
        return (notes.sorted { $0.date < $1.date }, marked)
    }

    /// The time a meeting description stands for, from either calendar: the range at its
    /// start, ending at the note's time.
    public static func interval(of note: Note, calendar: WaybookCalendar) -> DateInterval? {
        guard let text = note.text, let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        let v = (1...4).compactMap { Range(m.range(at: $0), in: text).flatMap { Int(text[$0]) } }
        guard v.count == 4, v[0] < 24, v[1] < 60 else { return nil }
        let cal = gregorian(calendar)
        guard var start = cal.date(bySettingHour: v[0], minute: v[1], second: 0, of: note.date) else { return nil }
        if start >= note.date { start = cal.date(byAdding: .day, value: -1, to: start) ?? start }
        guard note.date.timeIntervalSince(start) <= 16 * 3600 else { return nil }
        return DateInterval(start: start, end: note.date)
    }

    nonisolated(unsafe) static let regex = try! NSRegularExpression(
        pattern: #"^\s*(\d{1,2}):(\d{2})\s*[–-]\s*(\d{1,2}):(\d{2})\b.*\((?:Kalender|calendar)\)\s*$"#)

    private static func hhmm(_ d: Date, _ calendar: WaybookCalendar) -> String {
        let c = gregorian(calendar).dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private static func gregorian(_ calendar: WaybookCalendar) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = calendar.timeZone
        return c
    }

    private static func sameMinute(_ a: Date, _ b: Date) -> Bool {
        Int(a.timeIntervalSince1970 / 60) == Int(b.timeIntervalSince1970 / 60)
    }
}
