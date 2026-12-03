import XCTest
@testable import WaybookKit

final class LunchBreakTests: XCTestCase {
    let wednesday = DayKey(year: 2026, month: 12, day: 2)

    func work(_ from: String, _ to: String?) -> Segment {
        Segment(id: "w" + from, start: t("2026-12-02 " + from), end: to.map { t("2026-12-02 " + $0) }, kind: .work,
                placeID: office.id, state: .detected, source: .geofence)
    }

    func proposal(_ segments: [Segment], now: String, start: Int = 12 * 60, length: TimeInterval = 40 * 60) -> Segment? {
        LunchBreak.proposal(day: wednesday, timeline: Timeline(segments: segments, trips: []), startMinutes: start,
                            length: length, calendar: cal, now: t(now))
    }

    func testAWholeDayAtTheOfficeGetsALunchBreak() {
        let p = proposal([work("08:07", "16:40")], now: "2026-12-02 18:00")
        XCTAssertEqual(p?.id, "lunch-2026-12-02")
        XCTAssertEqual(p?.start, t("2026-12-02 12:00"))
        XCTAssertEqual(p?.end, t("2026-12-02 12:40"))
        XCTAssertEqual(p?.kind, .break)
        XCTAssertEqual(p?.state, .detected)
        XCTAssertEqual(p?.placeID, office.id)
        XCTAssertEqual(proposal([work("08:07", "16:40")], now: "2026-12-02 18:00", start: 12 * 60 + 30)?.start,
                       t("2026-12-02 12:30"))
    }

    func testNotWhenThereIsNoNeedOrNoRoom() {
        // Still running: only from half an hour after the break and with 6 h of work.
        XCTAssertNil(proposal([work("08:07", nil)], now: "2026-12-02 13:30"))
        XCTAssertNotNil(proposal([work("08:07", nil)], now: "2026-12-02 14:20"))
        // A recorded break around lunch.
        let pause = Segment(id: "b", start: t("2026-12-02 12:15"), end: t("2026-12-02 12:50"), kind: .break,
                            state: .confirmed, source: .phone)
        XCTAssertNil(proposal([work("08:00", "12:15"), pause, work("12:50", "17:00")], now: "2026-12-02 18:00"))
        // Gone before lunch was over, or a short day.
        XCTAssertNil(proposal([work("07:00", "12:30")], now: "2026-12-02 18:00"))
        XCTAssertNil(proposal([work("10:00", "15:30")], now: "2026-12-02 18:00"))
        // Travelling at lunch time.
        let car = Segment(id: "c", start: t("2026-12-02 11:30"), end: t("2026-12-02 13:30"), kind: .travel,
                          transport: .car, state: .detected, source: .track)
        XCTAssertNil(proposal([work("07:00", "11:30"), car, work("13:30", "17:00")], now: "2026-12-02 18:00"))
    }

    func testPresumedBreakReplacesThePolicyBreak() throws {
        let derived = DerivedTimeline(segments: [work("08:07", "16:40")], trips: [])
        var overrides = Overrides()
        let before = Timeline(derived: derived, overrides: overrides)
        let policies = PolicySet([Policy()]).withMinimumBreak(40)
        let engine = EmployerEngine(policies: policies, dayData: DayData(), calendar: cal)
        let plain = engine.day(wednesday, timeline: before, now: t("2026-12-03 08:00"), separateBefore: 0,
                               previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(plain.policyBreak), 40)

        let lunch = try XCTUnwrap(LunchBreak.proposal(day: wednesday, timeline: before, startMinutes: 12 * 60,
                                                      length: 40 * 60, calendar: cal, now: t("2026-12-03 08:00")))
        try overrides.apply(.add(lunch), to: before, now: t("2026-12-03 08:00"))
        let after = Timeline(derived: derived, overrides: overrides)
        XCTAssertEqual(after.segments.map(\.kind), [.work, .break, .work])
        XCTAssertEqual(after.segments[1].id, "lunch-2026-12-02")
        let real = engine.day(wednesday, timeline: after, now: t("2026-12-03 08:00"), separateBefore: 0,
                              previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(real.policyBreak), 0)
        XCTAssertEqual(minutes(real.reported), 8 * 60)
    }

    func testMinimumBreakOverride() {
        let set = PolicySet([Policy()]).withMinimumBreak(40)
        let p = set.policies[0]
        XCTAssertEqual(p.breaks.map { Int($0.min) }, [40 * 60, 45 * 60])
        XCTAssertEqual(p.requiredBreak(forActive: 7 * 3600), 40 * 60)
        XCTAssertEqual(PolicySet([Policy()]).withMinimumBreak(50).policies[0].breaks.map { Int($0.min) }, [50 * 60, 50 * 60])
        XCTAssertEqual(PolicySet([Policy()]).withMinimumBreak(nil).policies[0].breaks.map { Int($0.min) }, [30 * 60, 45 * 60])
    }
}

final class PlaceAreaTests: XCTestCase {
    /// A large site: the main circle plus a second one 1 km east.
    let site = Place(id: "site", name: "Plant", kind: .workSite, latitude: 52.43, longitude: 10.79, radius: 300,
                     areas: [PlaceArea(latitude: 52.43, longitude: 10.8047, radius: 400)])

    func testAnyCircleCounts() {
        XCTAssertEqual(Geo.place(at: 52.43, 10.79, in: [site])?.id, "site")
        XCTAssertEqual(Geo.place(at: 52.43, 10.806, in: [site])?.id, "site")
        // Between the two circles, outside both.
        XCTAssertNil(Geo.place(at: 52.43, 10.7975, in: [site]))
        // A small place inside the site wins where it is.
        let canteen = Place(id: "c", name: "Canteen", kind: .workSite, latitude: 52.4301, longitude: 10.8050, radius: 100)
        XCTAssertEqual(Geo.place(at: 52.4301, 10.8050, in: [site, canteen])?.id, "c")
    }

    func testOldPlacesDecodeAndCirclesEdit() throws {
        let json = #"{"id":"office","name":"Office","kind":"work-site","latitude":52.1,"longitude":10.5,"radius":200}"#
        var p = try JSONDecoder().decode(Place.self, from: Data(json.utf8))
        XCTAssertEqual(p.areas, [])
        XCTAssertEqual(p.circles.count, 1)
        p.areas.append(PlaceArea(latitude: 52.2, longitude: 10.6, radius: 150))
        p.setCircle(1, to: PlaceArea(latitude: 52.3, longitude: 10.7, radius: 250))
        p.setCircle(0, to: PlaceArea(latitude: 52.0, longitude: 10.4, radius: 120))
        XCTAssertEqual(p.circles.map(\.radius), [120, 250])
        let again = try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(again, p)
    }
}

/// The owner's Wednesday (2 Dec): the work entry confirmed in the afternoon, the presumed
/// lunch break confirmed in the evening. Both are the user's own entries.
final class UserBreakTests: XCTestCase {
    let wednesday = DayKey(year: 2026, month: 12, day: 2)
    let work = Segment(id: "sdf722f2b7169", start: t("2026-12-02 08:07"), end: t("2026-12-02 16:40"), kind: .work,
                       placeID: office.id, state: .confirmed, source: .geofence)
    let lunch = Segment(id: "lunch-2026-12-02", start: t("2026-12-02 12:00"), end: t("2026-12-02 12:30"), kind: .break,
                        placeID: office.id, state: .confirmed, source: .phone)

    func timeline() -> (Overrides, Timeline) {
        let derived = DerivedTimeline(segments: [work], trips: [])
        let overrides = Overrides(segments: [work.id: work, lunch.id: lunch])
        return (overrides, Timeline(derived: derived, overrides: overrides))
    }

    func testTheirBreakCutsTheirConfirmedWork() {
        let (_, tl) = timeline()
        XCTAssertEqual(tl.segments.map(\.kind), [.work, .break, .work])
        XCTAssertEqual(tl.segments.map(\.id), ["sdf722f2b7169", "lunch-2026-12-02", "sdf722f2b7169.1"])
        let day = cal.dayInterval(wednesday)
        XCTAssertEqual(minutes(tl.totals(in: day, now: t("2026-12-03 03:00")).work), 8 * 60 + 3)
        XCTAssertEqual(minutes(tl.totals(in: day, now: t("2026-12-03 03:00")).breaks), 30)

        // Not reported any more: what's left is rounding (08:07 → 08:00, 16:40 → 16:45).
        let engine = EmployerEngine(policies: PolicySet([Policy()]), dayData: DayData(), calendar: cal)
        let d = engine.day(wednesday, timeline: tl, now: t("2026-12-03 03:00"), separateBefore: 0, previousEnd: nil, isPast: true)
        XCTAssertEqual(minutes(d.policyBreak), 0)
        XCTAssertEqual(minutes(d.reported), 8 * 60 + 15)
        XCTAssertEqual(minutes(d.toSeparate), -12)
    }

    func testEditingAPieceKeepsItsOwnTimes() throws {
        var (overrides, tl) = timeline()
        try overrides.apply(.delete("lunch-2026-12-02"), to: tl, now: t("2026-12-03 08:00"))
        XCTAssertEqual(Timeline(derived: DerivedTimeline(segments: [work], trips: []), overrides: overrides).segments.count, 1)

        (overrides, tl) = timeline()
        var later = try XCTUnwrap(tl.segments.first { $0.id == "sdf722f2b7169.1" })
        later.end = t("2026-12-02 17:00")
        try overrides.apply(.update(later), to: tl, now: t("2026-12-03 08:00"))
        let after = Timeline(derived: DerivedTimeline(segments: [work], trips: []), overrides: overrides)
        XCTAssertEqual(after.segments.map { ReportFormat.time($0.start, calendar: cal) + "-" + ReportFormat.time($0.end, calendar: cal) },
                       ["08:07-12:00", "12:00-12:30", "12:30-17:00"])
    }
}
