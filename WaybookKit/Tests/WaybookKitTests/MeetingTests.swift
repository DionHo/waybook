import XCTest
@testable import WaybookKit

final class MeetingTests: XCTestCase {
    let tuesday = DayKey(year: 2026, month: 12, day: 1)
    let standup = CalendarMeeting(id: "AAMk-1|1796108400", start: t("2026-12-01 09:00"), end: t("2026-12-01 10:30"),
                                  title: "Projektmeeting ")

    func testMeetingBecomesTheSameDescriptionAsFromThePC() {
        let note = MeetingNotes.note(standup, language: "de", calendar: cal)
        XCTAssertEqual(note.text, "09:00–10:30 Projektmeeting (Kalender)")
        XCTAssertEqual(note.date, t("2026-12-01 10:30"))
        XCTAssertTrue(note.id.hasPrefix("cal"))
        XCTAssertEqual(note.id.count, 19)
        XCTAssertEqual(note.id, MeetingNotes.note(standup, language: "en", calendar: cal).id)
        XCTAssertNotEqual(note.id, CalendarMeeting(id: "AAMk-1|1796194800", start: standup.start, end: standup.end, title: "").noteID)
        var untitled = standup
        untitled.title = ""
        XCTAssertEqual(MeetingNotes.text(untitled, language: "en", calendar: cal), "09:00–10:30 Meeting (calendar)")

        // The range is read back from either calendar's descriptions.
        XCTAssertEqual(MeetingNotes.interval(of: note, calendar: cal), DateInterval(start: standup.start, end: standup.end))
        let pc = Note(id: "pc123", date: t("2026-12-01 14:00"), language: "en", device: .pc,
                      text: "13:30-14:00 1:1 with Anna (calendar)", transcriptState: .done, confirmed: true)
        XCTAssertEqual(MeetingNotes.interval(of: pc, calendar: cal)?.start, t("2026-12-01 13:30"))
        let plain = Note(id: "n", date: t("2026-12-01 14:00"), language: "de", device: .phone,
                         text: "09:00–10:30 Prüfstand", transcriptState: .done)
        XCTAssertNil(MeetingNotes.interval(of: plain, calendar: cal))
    }

    func testOnlyPastUnhandledMeetingsArriveOnce() {
        let later = CalendarMeeting(id: "later", start: t("2026-12-01 15:00"), end: t("2026-12-01 16:00"), title: "Review")
        let fromPC = CalendarMeeting(id: "pc-too", start: t("2026-12-01 11:00"), end: t("2026-12-01 11:30"), title: "Abstimmung")
        let deleted = CalendarMeeting(id: "gone", start: t("2026-12-01 08:00"), end: t("2026-12-01 08:15"), title: "Daily")
        let pcNote = Note(id: "pcabc", date: t("2026-12-01 11:30"), language: "de", device: .pc,
                          text: "11:00–11:30 Abstimmung (Kalender)", transcriptState: .done, confirmed: true)
        let (notes, handled) = MeetingNotes.fresh([later, fromPC, deleted, standup, standup], existing: [pcNote],
                                                  handled: [deleted.noteID], now: t("2026-12-01 12:00"),
                                                  language: "de", calendar: cal)
        XCTAssertEqual(notes.map(\.id), [standup.noteID])
        XCTAssertEqual(Set(handled.keys), [standup.noteID, fromPC.noteID])

        // The PC sends the same meeting later: it isn't added twice.
        let log = "# waybook log v1\n2026-12-01 10:30 note de \"09:00–10:30 Projektmeeting (Kalender)\" #pc9a8b7c6d5e\n"
        let (parsed, issues) = WorkLogParser(fallbackTimeZone: cal.timeZone).parse(log)
        XCTAssertEqual(issues, [])
        let plan = WorkLogImporter.plan(parsed, timeline: Timeline(segments: [], trips: []), overrides: Overrides(),
                                        notes: notes, places: [], now: t("2026-12-01 12:00"))
        XCTAssertEqual(plan.notes, [])
    }

    // MARK: padding breaks around meetings

    func homeOffice() -> Timeline {
        Timeline(segments: [Segment(id: "w", start: t("2026-12-01 08:00"), end: t("2026-12-01 15:00"), kind: .work,
                                    placeID: home.id, state: .confirmed, source: .phone)], trips: [])
    }

    func paddingBreaks(meetings: [(String, String)], policy: Policy = Policy()) -> [String] {
        let engine = EmployerEngine(policies: PolicySet([policy]), dayData: DayData(), calendar: cal,
                                    meetings: meetings.map { DateInterval(start: t("2026-12-01 " + $0.0), end: t("2026-12-01 " + $0.1)) })
        let d = engine.day(tuesday, timeline: homeOffice(), now: t("2026-12-02 12:00"), separateBefore: 0,
                           previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(d.reported), 6 * 60 + 30)
        return d.segments.filter { $0.kind == .policyBreak }.map {
            ReportFormat.time($0.start, calendar: cal) + "-" + ReportFormat.time($0.end, calendar: cal)
        }
    }

    func testPaddingBreakWrapsAroundAMeeting() {
        XCTAssertEqual(paddingBreaks(meetings: []), ["11:15-11:45"])
        XCTAssertEqual(paddingBreaks(meetings: [("11:00", "12:00")]), ["12:00-12:30"])
        // Five free minutes before a meeting wouldn't count as a break: skipped.
        XCTAssertEqual(paddingBreaks(meetings: [("11:20", "12:00")]), ["12:00-12:30"])
        // A meeting further away doesn't move it.
        XCTAssertEqual(paddingBreaks(meetings: [("13:00", "14:00")]), ["11:15-11:45"])
        // Meetings all day: the break goes over one rather than nowhere.
        XCTAssertEqual(paddingBreaks(meetings: [("08:00", "15:00")]), ["14:15-14:45"])

        var policy = Policy()
        policy.avoidMeetings = false
        XCTAssertEqual(paddingBreaks(meetings: [("11:00", "12:00")], policy: policy), ["11:15-11:45"])
    }

    func testPolicyAvoidSetting() {
        let (set, issues) = PolicySet.parse("""
        policies:
          - valid_from: 2026-01-01
            padding_break:
              avoid: []
        """)
        XCTAssertEqual(issues, [])
        XCTAssertEqual(set.policies.first?.avoidMeetings, false)
        let (template, problems) = PolicySet.parse(PolicySet.template)
        XCTAssertEqual(problems, [])
        XCTAssertEqual(template.policies.first?.avoidMeetings, true)
    }
}
