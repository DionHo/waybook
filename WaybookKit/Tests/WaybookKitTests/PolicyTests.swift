import XCTest
@testable import WaybookKit

final class YamlLiteTests: XCTestCase {
    func testBlocksListsAndInline() throws {
        let doc = try YamlLite.parse("""
        # comment
        version: 1
        policies:
          - valid_from: 2026-01-01   # trailing comment
            window: { start: "06:00", end: "22:00" }
            workdays: [mon, tue]
            breaks:
              - { after: 6h, min: 30m }
              - after: 9h
                min: 45m
          - valid_from: "2027-01-01"
        name: 'Quoted # not a comment'
        """)
        XCTAssertEqual(doc["version"]?.string, "1")
        let list = doc["policies"]!.items
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0]["valid_from"]?.string, "2026-01-01")
        XCTAssertEqual(list[0]["window"]?["start"]?.string, "06:00")
        XCTAssertEqual(list[0]["workdays"]?.items.compactMap(\.string), ["mon", "tue"])
        XCTAssertEqual(list[0]["breaks"]?.items[1]["min"]?.string, "45m")
        XCTAssertEqual(list[0]["breaks"]?.items[1].line, 9)
        XCTAssertEqual(list[1]["valid_from"]?.string, "2027-01-01")
        XCTAssertEqual(doc["name"]?.string, "Quoted # not a comment")
    }

    func testErrorsCarryLineNumbers() {
        XCTAssertThrowsError(try YamlLite.parse("a: 1\nb: 2\na: 3")) { e in
            XCTAssertEqual((e as? YamlError)?.line, 3)
        }
        XCTAssertThrowsError(try YamlLite.parse("a:\n  b: 1\n    c: 2")) { e in
            XCTAssertEqual((e as? YamlError)?.line, 3)
        }
        XCTAssertThrowsError(try YamlLite.parse("a: 1\njust text")) { e in
            XCTAssertEqual((e as? YamlError)?.line, 2)
        }
        XCTAssertThrowsError(try YamlLite.parse("a: { b: 1")) { e in
            XCTAssertEqual((e as? YamlError)?.line, 1)
        }
    }
}

final class PolicyParsingTests: XCTestCase {
    func testTemplateGivesTheDefaults() {
        let (set, issues) = PolicySet.parse(PolicySet.template)
        XCTAssertEqual(issues, [])
        XCTAssertEqual(set.absenceTypes.map(\.id), ["vacation", "release", "sick"])
        XCTAssertEqual(set.absenceTypes.map(\.name), ["Urlaub", "Freistellungstag", "Arbeitsunfähigkeit"])
        XCTAssertTrue(set.absenceTypes.allSatisfy(\.creditsTarget))
        var expected = Policy()
        expected.validFrom = DayKey(year: 2026, month: 1, day: 1)
        XCTAssertEqual(set.policies, [expected])
        XCTAssertEqual(set.balancesStart, DayKey(year: 2026, month: 11, day: 30))
        XCTAssertEqual(expected.dailyTarget, 7 * 3600)
        XCTAssertEqual(expected.overtimeStart, 14 * 3600)
    }

    func testValuesAndVersions() {
        let (set, issues) = PolicySet.parse("""
        policies:
          - valid_from: 2026-01-01
          - valid_from: 2027-03-01
            week: { target_hours: 38.5, workdays: [mon, tue, wed, thu] }
            daily_cap: { default: 9h30m }
            travel_time: passive_factor
            passive_factor: 0.5
            rounding: { step: 5m, mode: up }
        """)
        XCTAssertEqual(issues, [])
        let old = set.policy(for: DayKey(year: 2027, month: 2, day: 28))
        let new = set.policy(for: DayKey(year: 2027, month: 3, day: 1))
        XCTAssertEqual(old.weeklyTarget, 35 * 3600)
        XCTAssertEqual(new.weeklyTarget, 38.5 * 3600)
        XCTAssertEqual(new.workdays, [2, 3, 4, 5])
        XCTAssertEqual(new.dailyCap, 9.5 * 3600)
        XCTAssertEqual(new.travelTime, .passiveFactor(0.5))
        XCTAssertEqual(new.roundingStep, 5 * 60)
        XCTAssertEqual(new.rounding, .up)
    }

    func testAbsenceTypes() {
        let (set, issues) = PolicySet.parse("""
        absence_types:
          - { id: vacation, name: Urlaub }
          - { id: gleit, name: Gleittag, credits_target: false }
          - { id: timeOff }
          - { name: no id }
          - { id: gleit, name: twice }
          - { id: x, credits_target: maybe }
        policies:
          - valid_from: 2026-01-01
        """)
        XCTAssertEqual(issues.map(\.line), [5, 6, 7])
        XCTAssertEqual(set.absenceTypes.map(\.id), ["vacation", "gleit", "timeOff", "x"])
        XCTAssertEqual(set.absenceTypes[1], AbsenceType(id: "gleit", name: "Gleittag", creditsTarget: false))
        // A built-in id without a name keeps the app's translated name and its rule.
        XCTAssertEqual(set.absenceTypes[2], AbsenceType(id: "timeOff", name: nil, creditsTarget: false))
        // Days may refer to kinds no longer listed.
        XCTAssertEqual(set.absenceType("sick"), AbsenceType(id: "sick"))
        XCTAssertEqual(set.absenceType("old"), AbsenceType(id: "old", name: "old"))
        XCTAssertEqual(PolicySet.parse("policies:\n  - valid_from: 2026-01-01").0.absenceTypes, AbsenceType.defaults)
    }

    func testProblemsAreReportedByLine() {
        let (set, issues) = PolicySet.parse("""
        policies:
          - valid_from: 2026-01-01
            min_night_rest: lots
            window: { start: "6 o'clock", end: "22:00" }
        """)
        XCTAssertEqual(issues.map(\.line), [3, 4])
        XCTAssertEqual(set.policies[0].minNightRest, 8 * 3600)
        let (_, broken) = PolicySet.parse("policies:\n  - valid_from: 2026-01-01\n\tweek: 1")
        XCTAssertEqual(broken.first?.line, 3)
    }

    func testDurations() {
        XCTAssertEqual(PolicySet.duration("8h"), 8 * 3600)
        XCTAssertEqual(PolicySet.duration("1h30m"), 5400)
        XCTAssertEqual(PolicySet.duration("7,5h"), 7.5 * 3600)
        XCTAssertEqual(PolicySet.duration("7:30"), 7.5 * 3600)
        XCTAssertEqual(PolicySet.duration("-2h"), -7200)
        XCTAssertEqual(PolicySet.duration("14"), 14 * 3600)
        XCTAssertNil(PolicySet.duration("soon"))
    }
}

final class HolidayTests: XCTestCase {
    func testEaster() {
        XCTAssertEqual(GermanHolidays.easterSunday(2026), DayKey(year: 2026, month: 4, day: 5))
        XCTAssertEqual(GermanHolidays.easterSunday(2027), DayKey(year: 2027, month: 3, day: 28))
        XCTAssertEqual(GermanHolidays.easterSunday(2024), DayKey(year: 2024, month: 3, day: 31))
    }

    func testNiedersachsen() {
        let h = GermanHolidays.holidays(year: 2026, region: "DE-NI")
        XCTAssertEqual(h.count, 10)
        XCTAssertEqual(h[DayKey(year: 2026, month: 4, day: 3)], "Karfreitag")
        XCTAssertEqual(h[DayKey(year: 2026, month: 5, day: 14)], "Christi Himmelfahrt")
        XCTAssertEqual(h[DayKey(year: 2026, month: 5, day: 25)], "Pfingstmontag")
        XCTAssertEqual(h[DayKey(year: 2026, month: 10, day: 31)], "Reformationstag")
        XCTAssertNil(h[DayKey(year: 2026, month: 6, day: 4)], "no Fronleichnam in NI")
        XCTAssertNil(h[DayKey(year: 2026, month: 12, day: 24)], "24 Dec is a workday")
    }

    func testOtherStates() {
        XCTAssertEqual(GermanHolidays.holidays(year: 2026, region: "DE-SN")[DayKey(year: 2026, month: 11, day: 18)], "Buß- und Bettag")
        XCTAssertEqual(GermanHolidays.holidays(year: 2026, region: "DE-BY")[DayKey(year: 2026, month: 6, day: 4)], "Fronleichnam")
        XCTAssertEqual(GermanHolidays.holidays(year: 2026, region: "DE").count, 9)
        XCTAssertEqual(GermanHolidays.holidays(year: 2017, region: "DE")[DayKey(year: 2017, month: 10, day: 31)], "Reformationstag")
    }
}

final class EmployerEngineTests: XCTestCase {
    let tuesday = DayKey(year: 2026, month: 12, day: 1)

    func seg(_ from: String, _ to: String, _ kind: SegmentKind, place: String? = nil, transport: TransportMode? = nil,
             drove: Bool? = nil, state: EntryState = .confirmed) -> Segment {
        Segment(id: WaybookID.make(), start: t(from), end: t(to), kind: kind, placeID: place, transport: transport,
                drove: drove, state: state, source: .phone)
    }

    func engine(_ data: DayData = DayData(), policy: Policy = Policy()) -> EmployerEngine {
        EmployerEngine(policies: PolicySet([policy]), dayData: data, calendar: cal)
    }

    func hm(_ d: Date?) -> String { ReportFormat.time(d, calendar: cal) }

    /// SPEC 6.2: the trip day, driving yourself.
    func specTrip() -> Timeline {
        Timeline(segments: [
            seg("2026-12-01 05:31", "2026-12-01 08:31", .travel, transport: .car, drove: true),
            seg("2026-12-01 08:31", "2026-12-01 12:15", .work, place: customer.id),
            seg("2026-12-01 12:15", "2026-12-01 12:45", .break, place: customer.id),
            seg("2026-12-01 12:45", "2026-12-01 18:02", .work, place: customer.id),
            seg("2026-12-01 18:02", "2026-12-01 21:04", .travel, transport: .car, drove: true),
        ], trips: [Trip(id: "t1", start: t("2026-12-01 05:31"), end: t("2026-12-01 21:04"), state: .confirmed)])
    }

    func testSpecExample() {
        let d = engine().day(tuesday, timeline: specTrip(), now: t("2026-12-02 12:00"), separateBefore: 0,
                             previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(d.real.active), 15 * 60 + 3)
        XCTAssertEqual(d.cap, 10 * 3600)
        XCTAssertEqual(hm(d.start), "06:00")
        XCTAssertEqual(hm(d.end), "21:00")
        XCTAssertEqual(minutes(d.reported), 600)
        XCTAssertEqual(minutes(d.toSeparate), 5 * 60 + 3)
        let pb = d.segments.filter { $0.kind == .policyBreak }
        XCTAssertEqual(pb.count, 1)
        XCTAssertEqual(hm(pb.first?.start), "13:32")
        XCTAssertEqual(hm(pb.first?.end), "18:02")
        XCTAssertEqual(minutes(d.segments.filter { $0.kind == .outsideWindow }.map(\.duration).reduce(0, +)), 29)
        XCTAssertTrue(d.flags.contains(.capped(10 * 3600)))
        XCTAssertTrue(d.flags.contains { if case .clipped = $0 { return true }; return false })
        XCTAssertEqual(minutes(d.breaks), 30 + 270)
    }

    func testTripWithoutDrivingHas14HourCap() {
        let tl = Timeline(segments: [
            seg("2026-12-01 06:00", "2026-12-01 09:00", .travel, transport: .train),
            seg("2026-12-01 09:00", "2026-12-01 12:00", .work, place: customer.id),
            seg("2026-12-01 12:00", "2026-12-01 12:30", .break),
            seg("2026-12-01 12:30", "2026-12-01 17:30", .work, place: customer.id),
            seg("2026-12-01 17:30", "2026-12-01 20:30", .travel, transport: .train),
        ], trips: [Trip(id: "t", start: t("2026-12-01 06:00"), end: t("2026-12-01 20:30"), state: .confirmed)])
        let d = engine().day(tuesday, timeline: tl, now: t("2026-12-02 12:00"), separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(d.cap, 14 * 3600)
        // 14 h active needs 45 min of breaks: 15 min more than the real 30.
        XCTAssertEqual(minutes(d.reported), 13 * 60 + 45)
        let pb = d.segments.first { $0.kind == .policyBreak }
        XCTAssertEqual(hm(pb?.start), "17:15")
        XCTAssertEqual(hm(pb?.end), "17:30")
        XCTAssertTrue(d.flags.contains(.breaksAdded))
    }

    func testUnansweredCarCountsAsDriving() {
        let tl = Timeline(segments: [
            seg("2026-12-01 06:00", "2026-12-01 18:00", .travel, transport: .car),
        ], trips: [Trip(id: "t", start: t("2026-12-01 06:00"), end: t("2026-12-01 18:00"), state: .detected)])
        let d = engine().day(tuesday, timeline: tl, now: t("2026-12-02 12:00"), separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(d.cap, 10 * 3600)
        XCTAssertTrue(d.flags.contains(.driverUnknown))
        XCTAssertEqual(minutes(d.reported), 600)
    }

    func testMissingBreakIsPlacedInsideTheDay() {
        // 7 h of home office without a pause: 30 min break, in the middle, not at the end.
        let tl = Timeline(segments: [seg("2026-12-01 08:00", "2026-12-01 15:00", .work, place: home.id)], trips: [])
        let d = engine().day(tuesday, timeline: tl, now: t("2026-12-02 12:00"), separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(d.reported), 6 * 60 + 30)
        XCTAssertEqual(hm(d.start), "08:00")
        XCTAssertEqual(hm(d.end), "15:00")
        let pb = d.segments.first { $0.kind == .policyBreak }
        XCTAssertEqual(hm(pb?.start), "11:15")
        XCTAssertEqual(hm(pb?.end), "11:45")
        XCTAssertEqual(minutes(d.toSeparate), 30)
    }

    func testSixHoursTwentyReportsSixHours() {
        let tl = Timeline(segments: [seg("2026-12-01 08:00", "2026-12-01 14:20", .work, place: office.id)], trips: [])
        let d = engine().day(tuesday, timeline: tl, now: t("2026-12-02 12:00"), separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(d.reported), 6 * 60)
    }

    func testShortBreaksDontCount() {
        // With 5-minute rounding a 10-minute pause survives, but it isn't a break by law.
        var policy = Policy()
        policy.roundingStep = 5 * 60
        let tl = Timeline(segments: [
            seg("2026-12-01 08:00", "2026-12-01 12:00", .work, place: office.id),
            seg("2026-12-01 12:00", "2026-12-01 12:10", .break),
            seg("2026-12-01 12:10", "2026-12-01 15:10", .work, place: office.id),
        ], trips: [])
        let d = engine(policy: policy).day(tuesday, timeline: tl, now: t("2026-12-02 12:00"), separateBefore: 0,
                                           previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(d.reported), 6 * 60 + 30)
        XCTAssertEqual(minutes(EmployerEngine.countedBreaks(d.segments)), 30)
    }

    func testRoundingKeepsTheInvariant() {
        let tl = Timeline(segments: [seg("2026-12-01 08:07", "2026-12-01 13:52", .work, place: office.id)], trips: [])
        let d = engine().day(tuesday, timeline: tl, now: t("2026-12-02 12:00"), separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(hm(d.start), "08:00")
        XCTAssertEqual(hm(d.end), "13:45")
        XCTAssertEqual(d.reported + d.toSeparate, d.real.active, accuracy: 0.001)
    }

    func testWindowAndNightRest() {
        let tl = Timeline(segments: [
            seg("2026-11-30 14:00", "2026-11-30 23:30", .work, place: home.id),
            seg("2026-12-01 05:00", "2026-12-01 09:00", .work, place: home.id),
        ], trips: [])
        let result = engine().compute(from: DayKey(year: 2026, month: 11, day: 30), to: tuesday, timeline: tl,
                                      now: t("2026-12-02 12:00"))
        let monday = result.days[0], tue = result.days[1]
        XCTAssertEqual(hm(monday.end), "22:00")
        XCTAssertEqual(hm(tue.start), "06:00")
        // 22:00 → 06:00 is exactly the minimum: no flag.
        XCTAssertFalse(tue.flags.contains { if case .nightRest = $0 { return true }; return false })
    }

    func testWeekendChoices() {
        let saturday = DayKey(year: 2026, month: 12, day: 5)
        let tl = Timeline(segments: [seg("2026-12-05 10:00", "2026-12-05 12:00", .work, place: home.id)], trips: [])
        let now = t("2026-12-07 12:00")
        var d = engine().day(saturday, timeline: tl, now: now, separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertTrue(d.needsDecision)
        XCTAssertEqual(d.reported, 0)
        XCTAssertEqual(minutes(d.toSeparate), 120)

        var data = DayData(weekendDefault: .reportAsIs)
        d = engine(data).day(saturday, timeline: tl, now: now, separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertFalse(d.needsDecision)
        XCTAssertEqual(minutes(d.reported), 120)
        XCTAssertEqual(minutes(d.overtime), 120)

        data.update(saturday) { $0.weekend = .leaveOut }
        d = engine(data).day(saturday, timeline: tl, now: now, separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(d.reported, 0)
        XCTAssertEqual(d.toSeparate, 0)
    }

    func testHolidayIsNoWorkday() {
        let christmas = DayKey(year: 2026, month: 12, day: 25)
        let d = engine().day(christmas, timeline: Timeline(segments: [], trips: []), now: t("2026-12-28 12:00"),
                             separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(d.holiday, "1. Weihnachtstag")
        XCTAssertEqual(d.target, 0)
        XCTAssertEqual(d.overtime, 0)
        XCTAssertFalse(d.flags.contains(.unaccounted))
    }

    func testVacationOnChristmasEveIsAFullDay() {
        var data = DayData()
        let eve = DayKey(year: 2026, month: 12, day: 24)
        data.setAbsence("vacation", for: eve)
        let d = engine(data).day(eve, timeline: Timeline(segments: [], trips: []), now: t("2026-12-28 12:00"),
                                 separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(d.target, 7 * 3600)
        XCTAssertEqual(d.credited, 7 * 3600)
        XCTAssertEqual(d.overtime, 0)
    }

    func testTimeOffKeepsTheTarget() {
        var data = DayData()
        data.setAbsence("timeOff", for: tuesday)
        let d = engine(data).day(tuesday, timeline: Timeline(segments: [], trips: []), now: t("2026-12-02 12:00"),
                                 separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(d.overtime), -420)
        XCTAssertFalse(d.flags.contains(.unaccounted))
    }

    func testDrawDownIsProposedAndAppliedWhenAccepted() {
        // Tuesday a long office day fills the separate balance; Wednesday 5 h of home office.
        let wednesday = DayKey(year: 2026, month: 12, day: 2)
        let tl = Timeline(segments: [
            seg("2026-12-01 07:00", "2026-12-01 12:00", .work, place: office.id),
            seg("2026-12-01 12:00", "2026-12-01 12:45", .break),
            seg("2026-12-01 12:45", "2026-12-01 19:45", .work, place: office.id),
            seg("2026-12-02 09:00", "2026-12-02 14:00", .work, place: home.id),
        ], trips: [])
        let now = t("2026-12-03 12:00")
        var result = engine().compute(from: tuesday, to: wednesday, timeline: tl, now: now)
        XCTAssertEqual(minutes(result.days[0].toSeparate), 120)
        XCTAssertTrue(result.days[1].drawDownOpen)
        XCTAssertEqual(minutes(result.days[1].drawDownProposed), 120)
        XCTAssertEqual(minutes(result.days[1].reported), 300)

        var data = DayData()
        data.update(wednesday) { $0.drawDown = true }
        result = engine(data).compute(from: tuesday, to: wednesday, timeline: tl, now: now)
        let wed = result.days[1]
        XCTAssertFalse(wed.drawDownOpen)
        XCTAssertEqual(minutes(wed.reported), 420)
        // 7 h need a 30 min break before the drawn-down hours.
        XCTAssertEqual(hm(wed.end), "16:30")
        XCTAssertEqual(minutes(EmployerEngine.countedBreaks(wed.segments)), 30)
        XCTAssertEqual(minutes(result.separateAfter), 0)
        // +14 h start, Monday 30 Nov empty −7 h, Tuesday +3 h (10 h), Wednesday ±0 (7 h).
        XCTAssertEqual(minutes(result.overtimeAfter), 10 * 60)
    }

    func testBalancesStartAtTheConfiguredDay() {
        let tl = Timeline(segments: [
            seg("2026-11-27 08:00", "2026-11-27 18:00", .work, place: office.id),
            seg("2026-11-30 08:00", "2026-11-30 16:30", .work, place: office.id),
        ], trips: [])
        let result = engine().compute(from: DayKey(year: 2026, month: 11, day: 27), to: DayKey(year: 2026, month: 11, day: 30),
                                      timeline: tl, now: t("2026-12-01 12:00"))
        XCTAssertEqual(result.overtimeBefore, 0)
        // Monday: 8:30 h span, 30 min policy break → 8:00 h reported, +1 h.
        XCTAssertEqual(minutes(result.overtimeAfter), 15 * 60)
        XCTAssertEqual(minutes(result.separateAfter), 30)
    }

    func testUnaccountedWorkday() {
        let d = engine().day(tuesday, timeline: Timeline(segments: [], trips: []), now: t("2026-12-02 12:00"),
                             separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertTrue(d.flags.contains(.unaccounted))
        XCTAssertEqual(minutes(d.overtime), -420)
    }

    func testReports() {
        let now = t("2026-12-02 12:00")
        let note = Note(id: "n1", date: t("2026-12-01 10:00"), language: "de", device: .watch, text: "Workshop; Inbetriebnahme",
                        transcriptState: .done, confirmed: true)
        let employer = ReportBuilder.build(.employer, from: tuesday, to: tuesday, timeline: specTrip(), engine: engine(),
                                           places: allPlaces, notes: [note], now: now)
        XCTAssertEqual(minutes(employer.total), 600)
        XCTAssertEqual(employer.separateAfter, 0)
        XCTAssertEqual(employer.trips.count, 1)
        XCTAssertEqual(hm(employer.trips[0].start), "06:00")
        XCTAssertEqual(hm(employer.trips[0].end), "21:00")
        XCTAssertEqual(employer.trips[0].destinations, ["Customer Wolfsburg"])
        let csv = ReportFormat.csv(employer, labels: ReportLabels(), calendar: cal)
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}"))
        XCTAssertTrue(csv.contains("2026-12-01;Tue;06:00;21:00;"))
        XCTAssertFalse(csv.contains("05:31"), "no real times in the employer report")
        XCTAssertFalse(csv.contains("Workshop"))

        let real = ReportBuilder.build(.real, from: tuesday, to: tuesday, timeline: specTrip(), engine: engine(),
                                       places: allPlaces, notes: [note], now: now)
        XCTAssertEqual(minutes(real.total), 903)
        XCTAssertEqual(minutes(real.separateAfter), 303)
        let realCSV = ReportFormat.csv(real, labels: ReportLabels(), calendar: cal)
        XCTAssertTrue(realCSV.contains("05:31;21:04"))
        XCTAssertTrue(realCSV.contains("\"10:00 Workshop; Inbetriebnahme\""))
    }

    func testReportIgnoresDaysBeforeTheBalanceStart() {
        let tl = Timeline(segments: [seg("2026-11-30 08:00", "2026-11-30 16:30", .work, place: office.id)], trips: [])
        let r = ReportBuilder.build(.employer, from: DayKey(year: 2026, month: 11, day: 1), to: DayKey(year: 2026, month: 11, day: 30),
                                    timeline: tl, engine: engine(), places: allPlaces, notes: [], now: t("2026-12-01 09:00"))
        XCTAssertEqual(r.days.count, 30)
        XCTAssertEqual(minutes(r.target), 420)
        XCTAssertEqual(minutes(r.overtime), 60)
        XCTAssertEqual(minutes(r.overtimeAfter), 15 * 60)
    }

    func testConfiguredAbsenceInReports() {
        var data = DayData()
        data.setAbsence("release", for: tuesday)
        let policies = PolicySet.parse(PolicySet.template).0
        let e = EmployerEngine(policies: policies, dayData: data, calendar: cal)
        let r = ReportBuilder.build(.employer, from: tuesday, to: tuesday, timeline: Timeline(segments: [], trips: []),
                                    engine: e, places: allPlaces, notes: [], now: t("2026-12-02 12:00"))
        XCTAssertEqual(r.days[0].overtime, 0)
        let csv = ReportFormat.csv(r, labels: ReportLabels(), calendar: cal)
        XCTAssertTrue(csv.contains(";Freistellungstag\r\n"))
        XCTAssertTrue(csv.contains("Freistellungstag (days);1"))
        XCTAssertTrue(csv.contains("Urlaub (days);0"))
    }

    /// Two office days of 9:00 h each (2:00 h over the 7:00 h target); 1:30 h of the first
    /// moved to registered overtime.
    func registeredWeek() -> (EmployerEngine, Timeline) {
        var data = DayData()
        data.update(tuesday) { $0.registeredOvertime = 90 * 60 }
        let tl = Timeline(segments: [
            seg("2026-12-01 08:00", "2026-12-01 12:00", .work, place: office.id),
            seg("2026-12-01 12:00", "2026-12-01 12:30", .break, place: office.id),
            seg("2026-12-01 12:30", "2026-12-01 17:30", .work, place: office.id),
            seg("2026-12-02 08:00", "2026-12-02 12:00", .work, place: office.id),
            seg("2026-12-02 12:00", "2026-12-02 12:30", .break, place: office.id),
            seg("2026-12-02 12:30", "2026-12-02 17:30", .work, place: office.id),
        ], trips: [])
        return (engine(data), tl)
    }

    func testRegisteredOvertimeLeavesTheOvertimeBalance() {
        let (e, tl) = registeredWeek()
        let wednesday = DayKey(year: 2026, month: 12, day: 2)
        let r = e.compute(from: tuesday, to: wednesday, timeline: tl, now: t("2026-12-03 12:00"))
        XCTAssertEqual(minutes(r.days[0].reported), 540, "the employer still sees the hours")
        XCTAssertEqual(minutes(r.days[0].toSeparate), 0)
        XCTAssertEqual(minutes(r.days[0].registered), 90)
        XCTAssertEqual(minutes(r.days[0].overtime), 30)
        XCTAssertEqual(minutes(r.days[1].overtime), 120)
        XCTAssertEqual(minutes(r.overtimeAfter - r.overtimeBefore), 150)
        XCTAssertEqual(minutes(r.registeredBefore), 0)
        XCTAssertEqual(minutes(r.registeredAfter), 90)
        // Nothing is lost: what left the overtime balance is in registered overtime.
        let plain = engine().compute(from: tuesday, to: wednesday, timeline: tl, now: t("2026-12-03 12:00"))
        XCTAssertEqual(plain.overtimeAfter, r.overtimeAfter + r.registeredAfter)
    }

    func testRegisteredOvertimeInReports() {
        let (e, tl) = registeredWeek()
        let wednesday = DayKey(year: 2026, month: 12, day: 2)
        let r = ReportBuilder.build(.employer, from: wednesday, to: wednesday, timeline: tl, engine: e,
                                    places: allPlaces, notes: [], now: t("2026-12-03 12:00"))
        XCTAssertEqual(minutes(r.registeredBefore), 90)
        XCTAssertEqual(minutes(r.registeredAfter), 90)
        let csv = ReportFormat.csv(r, labels: ReportLabels(), calendar: cal)
        XCTAssertTrue(csv.contains("Registered overtime at the end;+1:30"))
        let first = ReportBuilder.build(.employer, from: tuesday, to: tuesday, timeline: tl, engine: e,
                                        places: allPlaces, notes: [], now: t("2026-12-03 12:00"))
        let row = ReportFormat.row(first.days[0], kind: .employer, labels: ReportLabels(), calendar: cal)
        XCTAssertEqual(row[9], "+0:30")
        XCTAssertEqual(row.last, "Registered overtime +1:30")
        // A month without any never mentions it.
        let none = ReportBuilder.build(.employer, from: tuesday, to: wednesday, timeline: tl, engine: engine(),
                                       places: allPlaces, notes: [], now: t("2026-12-03 12:00"))
        XCTAssertFalse(ReportFormat.csv(none, labels: ReportLabels(), calendar: cal).contains("Registered"))
    }

    func testOldDayDataDecodesWithoutRegisteredOvertime() throws {
        let old = #"{"decisions":{"2026-12-01":{"drawDown":true}}}"#
        let data = try JSONDecoder().decode(DayData.self, from: Data(old.utf8))
        XCTAssertEqual(data.decision(tuesday).drawDown, true)
        XCTAssertNil(data.decision(tuesday).registeredOvertime)
        var cleared = DayData()
        cleared.update(tuesday) { $0.registeredOvertime = 3600 }
        cleared.update(tuesday) { $0.registeredOvertime = nil }
        XCTAssertTrue(cleared.decisions.isEmpty)
    }

    func testDurationFormat() {
        XCTAssertEqual(ReportFormat.duration(5 * 3600 + 3 * 60, sign: true), "+5:03")
        XCTAssertEqual(ReportFormat.duration(-45 * 60, sign: true), "-0:45")
        XCTAssertEqual(ReportFormat.duration(0, sign: true), "0:00")
    }
}
