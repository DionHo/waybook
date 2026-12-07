import XCTest
@testable import WaybookKit

final class WorkLogTests: XCTestCase {
    let now = t("2026-11-28 18:02")

    func tripTimeline() -> (DerivedTimeline, Timeline) {
        let d = build([
            ev("2026-11-17 05:31", .startTrip, id: "a"),
            ev("2026-11-17 08:31", .startWork, place: "cust-wob", id: "b"),
            ev("2026-11-17 12:15", .pause, id: "c"),
            ev("2026-11-17 12:45", .resume, id: "d"),
            ev("2026-11-17 18:02", .startTravel, id: "e"),
            ev("2026-11-17 21:04", .endTrip, id: "f"),
            ev("2026-11-18 23:30", .startWork, place: "office", id: "g"),
            ev("2026-11-19 01:15", .stop, id: "h"),
        ], now: "2026-11-28 18:02")
        return (d, Timeline(derived: d, overrides: Overrides()))
    }

    func text(anonymize: Bool = true) -> String {
        let (_, tl) = tripTimeline()
        var notes = [Note(id: "n1", date: t("2026-11-17 10:12"), language: "de", device: .watch,
                          text: "Vormittags Prüfstand-Auswertung, \"Teil 2\"", transcriptState: .done)]
        notes.append(Note(id: "n2", date: t("2026-11-17 11:00"), language: "de", device: .watch, transcriptState: .pending))
        let secret = Place(id: "doc", name: "Doctor", kind: .private, latitude: 1, longitude: 2)
        return WorkLogWriter(calendar: cal, anonymizePrivate: anonymize)
            .write(timeline: tl, places: allPlaces + [secret], notes: notes,
                   range: DateInterval(start: t("2026-11-16 00:00"), end: t("2026-11-23 00:00")),
                   exportedAt: now, device: .phone)
    }

    func testWriterOutput() {
        let out = text()
        XCTAssertTrue(out.hasPrefix("# waybook log v1\n# exported 2026-11-28T18:02:00+01:00 by phone\n# range 2026-11-16 2026-11-22\n# timezone Europe/Berlin\n"))
        XCTAssertTrue(out.contains("place cust-wob \"Customer Wolfsburg\" customer 52.42310,10.78650 r200"))
        XCTAssertTrue(out.contains("place home \"Home\" home\n"), "home without coordinates on the work log")
        XCTAssertFalse(out.contains("Doctor"))
        XCTAssertTrue(out.contains("trip 2026-11-17 05:31-21:04 confirmed #ta"))
        XCTAssertTrue(out.contains("2026-11-17 08:31-12:15 work at=cust-wob confirmed #sb"))
        XCTAssertTrue(out.contains("2026-11-17 10:12 note de \"Vormittags Prüfstand-Auswertung, \\\"Teil 2\\\"\" #n1"))
        XCTAssertFalse(out.contains("#n2"), "untranscribed notes are left out")
        XCTAssertTrue(out.contains("2026-11-18 23:30-01:15+1 work at=office confirmed #sg"))
    }

    func testParseRoundTrip() {
        let (log, issues) = WorkLogParser().parse(text())
        XCTAssertEqual(issues, [])
        XCTAssertEqual(log.exportedAt, now)
        XCTAssertEqual(log.timeZoneID, "Europe/Berlin")
        XCTAssertEqual(log.trips.first?.id, "ta")
        XCTAssertEqual(log.segments.count, 6)
        XCTAssertEqual(log.notes.first?.text, "Vormittags Prüfstand-Auswertung, \"Teil 2\"")
        let night = log.segments.first { $0.id == "sg" }!
        XCTAssertEqual(night.end, t("2026-11-19 01:15"))
        let (_, tl) = tripTimeline()
        let plan = WorkLogImporter.plan(log, timeline: tl, overrides: Overrides(), notes: [], places: allPlaces, now: now)
        XCTAssertEqual(plan.edits, [])
        XCTAssertEqual(plan.unchanged, 6)
        XCTAssertEqual(plan.places, [])
    }

    func testImportCorrections() {
        let edited = text()
            .replacingOccurrences(of: "2026-11-17 12:15-12:45 break at=cust-wob confirmed #sc",
                                  with: "2026-11-17 12:15-13:00 break at=cust-wob confirmed #sc")
            .replacingOccurrences(of: "2026-11-17 18:02-21:04 travel confirmed #se",
                                  with: "x 2026-11-17 18:02-21:04 travel confirmed #se")
            + "2026-11-18 17:45-18:20 work at=home source=pc detected\n"
            + "2026-11-18 18:30 note en \"Answered supplier mails\"\n"
            + "place site-b \"Site B\" work-site 52.30000,9.80000 r120\n"
        let (log, issues) = WorkLogParser().parse(edited)
        XCTAssertEqual(issues, [])
        let (d, tl) = tripTimeline()
        let plan = WorkLogImporter.plan(log, timeline: tl, overrides: Overrides(), notes: [], places: allPlaces, now: now)
        XCTAssertEqual(plan.conflicts, [])
        XCTAssertEqual(plan.edits.count, 3)
        XCTAssertEqual(plan.notes.first?.text, "Answered supplier mails")
        XCTAssertEqual(plan.places.first?.id, "site-b")

        let (o, failures) = Overrides().applying(plan.edits, derived: d, now: now)
        XCTAssertTrue(failures.isEmpty)
        let after = Timeline(derived: d, overrides: o)
        XCTAssertEqual(after.segments.first { $0.id == "sc" }?.end, t("2026-11-17 13:00"))
        XCTAssertNil(after.segments.first { $0.id == "se" })
        let pc = after.segments.first { $0.source == .pc }!
        XCTAssertEqual(pc.placeID, "home")
        XCTAssertEqual(pc.state, .detected)
    }

    func testPCMadeEntriesArriveOnce() {
        let pcLines = "2026-11-18 17:45-18:20 work source=pc detected #pc4f1e2d3c4b\n"
            + "2026-11-18 18:20 note de \"Angebot geprüft\" #pc9a8b7c6d5e\n"
            + "trip 2026-11-20 06:10-19:40 #pc0a1b2c3d4e\n"
        let (log, issues) = WorkLogParser().parse(text() + pcLines)
        XCTAssertEqual(issues, [])
        var (d, tl) = tripTimeline()
        var plan = WorkLogImporter.plan(log, timeline: tl, overrides: Overrides(), notes: [], places: allPlaces, now: now)
        XCTAssertEqual(plan.notes.map(\.id), ["pc9a8b7c6d5e"])
        let (o, failures) = Overrides().applying(plan.edits, derived: d, now: now)
        XCTAssertTrue(failures.isEmpty)
        tl = Timeline(derived: d, overrides: o)
        XCTAssertEqual(tl.segments.filter { $0.id == "pc4f1e2d3c4b" }.count, 1)
        XCTAssertEqual(tl.trips.filter { $0.id == "pc0a1b2c3d4e" }.count, 1)

        // The same file again: nothing new.
        plan = WorkLogImporter.plan(log, timeline: tl, overrides: o, notes: plan.notes, places: allPlaces, now: now)
        XCTAssertEqual(plan.edits.filter { if case .add = $0 { return true }; if case .addTrip = $0 { return true }; return false }.count, 0)
        XCTAssertEqual(plan.notes, [])
        _ = d
        d = DerivedTimeline()
    }

    func testConflictWhenPhoneChangedAfterExport() {
        let (d, tl) = tripTimeline()
        var phoneVersion = tl.segments.first { $0.id == "sb" }!
        phoneVersion.label = "Prüfstand"
        let (o, _) = Overrides().applying([.update(phoneVersion)], derived: d, now: t("2026-11-29 09:00"))
        let tlAfter = Timeline(derived: d, overrides: o)

        let edited = text().replacingOccurrences(of: "08:31-12:15 work at=cust-wob confirmed #sb",
                                                 with: "08:31-12:00 work at=cust-wob confirmed #sb")
        let (log, _) = WorkLogParser().parse(edited)
        let plan = WorkLogImporter.plan(log, timeline: tlAfter, overrides: o, notes: [], places: allPlaces, now: now)
        XCTAssertEqual(plan.conflicts.map(\.id), ["sb"])
        XCTAssertEqual(plan.conflicts.first?.file.end, t("2026-11-17 12:00"))
    }

    func testParserReportsBadLines() {
        let (log, issues) = WorkLogParser(fallbackTimeZone: berlin).parse("""
        2026-11-17 08:00-07:00 work
        2026-11-17 08:00-09:00 nap
        2026-11-17 08:00-09:00 work at="Meeting room" label="unclosed
        2026-11-17 09:00-10:00 work label="Design review" passenger
        """)
        XCTAssertEqual(issues.map(\.line), [1, 2, 3])
        XCTAssertEqual(log.segments.count, 1)
        XCTAssertEqual(log.segments[0].label, "Design review")
    }
}

final class PromptPlannerTests: XCTestCase {
    let settings: PromptSettings = {
        var s = PromptSettings()
        s.enabled = true
        return s
    }()

    func testRemindersAreOffUnlessTurnedOn() throws {
        let work = Segment(id: "s", start: t("2026-11-19 08:02"), end: nil, kind: .work, state: .detected, source: .geofence)
        XCTAssertEqual(PromptPlanner.workEnd(endedAt: t("2026-11-16 17:12"), lastNoteAt: nil, settings: PromptSettings(),
                                             calendar: cal, now: t("2026-11-16 17:12")), .skip)
        XCTAssertNil(PromptPlanner.noteGap(current: work, lastNoteAt: nil, lastPromptAt: nil, settings: PromptSettings(),
                                           calendar: cal, now: t("2026-11-19 09:00")))
        // Settings saved before the switch existed (both reminders on) come back off.
        let old = try JSONDecoder().decode(PromptSettings.self, from: Data(#"{"workEndEnabled":true,"noteGapEnabled":true}"#.utf8))
        XCTAssertFalse(old.enabled)
        XCTAssertTrue(old.workEndEnabled)
    }

    func testWorkEnd() {
        XCTAssertEqual(PromptPlanner.workEnd(endedAt: t("2026-11-16 17:12"), lastNoteAt: nil, settings: settings,
                                             calendar: cal, now: t("2026-11-16 17:12")), .now)
        XCTAssertEqual(PromptPlanner.workEnd(endedAt: t("2026-11-16 17:12"), lastNoteAt: t("2026-11-16 16:30"),
                                             settings: settings, calendar: cal, now: t("2026-11-16 17:12")), .skip)
        XCTAssertEqual(PromptPlanner.workEnd(endedAt: t("2026-11-17 21:04"), lastNoteAt: nil, settings: settings,
                                             calendar: cal, now: t("2026-11-17 21:04")), .at(t("2026-11-18 08:00")))
        var muted = settings
        muted.mutedUntil = PromptPlanner.muteUntil(after: t("2026-11-16 10:00"), settings: settings, calendar: cal)
        XCTAssertEqual(muted.mutedUntil, t("2026-11-17 07:00"))
        XCTAssertEqual(PromptPlanner.workEnd(endedAt: t("2026-11-16 17:12"), lastNoteAt: nil, settings: muted,
                                             calendar: cal, now: t("2026-11-16 17:12")), .skip)
    }

    func testNoteGapChoices() {
        XCTAssertEqual(PromptSettings.longerNoteGap(than: 3 * 3600), 4 * 3600)
        XCTAssertEqual(PromptSettings.shorterNoteGap(than: 3 * 3600), 150 * 60)
        XCTAssertEqual(PromptSettings.shorterNoteGap(than: 25 * 60), 20 * 60, "a value between steps goes to a step")
        XCTAssertNil(PromptSettings.shorterNoteGap(than: 20 * 60))
        XCTAssertNil(PromptSettings.longerNoteGap(than: 8 * 3600))
        var short = settings
        short.noteGap = 20 * 60
        let work = Segment(id: "s", start: t("2026-11-19 08:02"), end: nil, kind: .work, state: .detected, source: .geofence)
        XCTAssertEqual(PromptPlanner.noteGap(current: work, lastNoteAt: nil, lastPromptAt: nil, settings: short,
                                             calendar: cal, now: t("2026-11-19 08:05")), t("2026-11-19 08:22"))
    }

    func testNoteGap() {
        let work = Segment(id: "s", start: t("2026-11-19 08:02"), end: nil, kind: .work, state: .detected, source: .geofence)
        XCTAssertEqual(PromptPlanner.noteGap(current: work, lastNoteAt: nil, lastPromptAt: nil, settings: settings,
                                             calendar: cal, now: t("2026-11-19 09:00")), t("2026-11-19 11:02"))
        XCTAssertEqual(PromptPlanner.noteGap(current: work, lastNoteAt: t("2026-11-19 10:00"), lastPromptAt: nil,
                                             settings: settings, calendar: cal, now: t("2026-11-19 10:01")), t("2026-11-19 13:00"))
        let late = Segment(id: "l", start: t("2026-11-19 17:30"), end: nil, kind: .work, state: .detected, source: .geofence)
        XCTAssertNil(PromptPlanner.noteGap(current: late, lastNoteAt: nil, lastPromptAt: nil, settings: settings,
                                           calendar: cal, now: t("2026-11-19 17:31")), "would fire after 20:00")
        let pause = Segment(id: "p", start: t("2026-11-19 12:00"), end: nil, kind: .break, state: .confirmed, source: .phone)
        XCTAssertNil(PromptPlanner.noteGap(current: pause, lastNoteAt: nil, lastPromptAt: nil, settings: settings,
                                           calendar: cal, now: t("2026-11-19 12:01")))
    }
}
