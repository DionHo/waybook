import XCTest
@testable import WaybookKit

final class AwayTests: XCTestCase {
    // Home in Hildesheim; Goslar is ~40 km away, Hannover ~30 km.
    private let home = Place(id: Place.homeID, name: "Home", kind: .home, latitude: 52.15, longitude: 9.95)

    private func p(_ time: String, _ lat: Double, _ lon: Double) -> TrackPoint {
        TrackPoint(t: t(time), lat: lat, lon: lon)
    }

    func testPeriodFromLeavingToComingBack() {
        let points = [
            p("2026-11-07 08:00", 52.15, 9.95),     // at home
            p("2026-11-07 08:40", 51.95, 10.20),    // ~28 km: still inside 30 km
            p("2026-11-07 09:10", 51.90, 10.43),    // Goslar
            p("2026-11-07 15:00", 51.80, 10.62),    // Braunlage, farthest
            p("2026-11-08 17:00", 51.90, 10.43),
            p("2026-11-08 18:10", 52.15, 9.95),     // home again
            p("2026-11-08 20:00", 52.15, 9.95),
        ]
        let periods = AwayDetector.periods(points: points, visits: [], home: home, radius: 30_000, now: t("2026-11-10 12:00"))
        XCTAssertEqual(periods.count, 1)
        XCTAssertEqual(periods[0].start, t("2026-11-07 08:40"))  // last position at home before leaving
        XCTAssertEqual(periods[0].end, t("2026-11-08 18:10"))
        XCTAssertEqual(periods[0].farLat, 51.80)
    }

    func testShortTripsAndOldHomeFixesDontStretchIt() {
        let points = [
            p("2026-11-07 06:00", 52.15, 9.95),
            p("2026-11-07 12:00", 51.90, 10.43),    // first fix away 6 h after the last at home
            p("2026-11-07 19:00", 51.90, 10.43),
            p("2026-11-07 19:30", 52.15, 9.95),
            p("2026-11-08 10:00", 51.90, 10.43),    // a 1-hour hop
            p("2026-11-08 11:00", 52.15, 9.95),
        ]
        let periods = AwayDetector.periods(points: points, visits: [], home: home, radius: 30_000, now: t("2026-11-10 12:00"))
        XCTAssertEqual(periods.count, 1)
        XCTAssertEqual(periods[0].start, t("2026-11-07 12:00"))
        XCTAssertEqual(periods[0].end, t("2026-11-07 19:30"))
    }

    func testStillAwayAndVisitsCount() {
        let visits = [Visit(arrival: t("2026-11-19 20:00"), departure: nil, lat: 51.90, lon: 10.43)]
        let points = [p("2026-11-19 17:00", 52.15, 9.95)]
        let periods = AwayDetector.periods(points: points, visits: visits, home: home, radius: 30_000, now: t("2026-11-20 14:00"))
        XCTAssertEqual(periods.count, 1)
        XCTAssertNil(periods[0].end)
        XCTAssertEqual(periods[0].start, t("2026-11-19 20:00"))
        XCTAssertEqual(AwayDetector.isAway(lat: 51.90, lon: 10.43, home: home, radius: 30_000), true)
        XCTAssertNil(AwayDetector.isAway(lat: 51.90, lon: 10.43, home: nil, radius: 30_000))
    }

    func testSuggestionsSkipWorkTripsHolidaysAndDismissed() {
        let weekend = AwayPeriod(start: t("2026-11-07 08:40"), end: t("2026-11-08 18:10"), farLat: 0, farLon: 0, farDistance: 0)
        let workTrip = AwayPeriod(start: t("2026-11-11 07:00"), end: t("2026-11-12 19:00"), farLat: 0, farLon: 0, farDistance: 0)
        let kept = AwayPeriod(start: t("2026-11-14 07:00"), end: t("2026-11-14 19:00"), farLat: 0, farLon: 0, farDistance: 0)
        let dismissed = AwayPeriod(start: t("2026-11-15 07:00"), end: t("2026-11-15 19:00"), farLat: 0, farLon: 0, farDistance: 0)
        let inHoliday = AwayPeriod(start: t("2026-08-02 07:00"), end: t("2026-08-05 19:00"), farLat: 0, farLon: 0, farDistance: 0)
        let holiday = Vacation(id: "v1", title: nil, start: t("2026-08-01 00:00"), end: t("2026-08-10 00:00"))
        let trips = [Trip(id: "t1", start: t("2026-11-14 06:00"), end: t("2026-11-14 20:00"), state: .confirmed),
                     Trip(id: "t2", start: t("2026-11-07 09:00"), end: t("2026-11-08 18:00"), state: .detected)]
        let list = AwayDetector.suggestions([weekend, workTrip, kept, dismissed, inHoliday], calendar: cal, now: t("2026-11-20 12:00"),
                                            isDayOff: { cal.isWeekend($0) }, vacations: [holiday], trips: trips,
                                            dismissed: [t("2026-11-15 07:20")])
        // The weekend stays although a detected trip covers it: making it a holiday drops that.
        XCTAssertEqual(list.map(\.start), [weekend.start])
    }

    func testAbsenceRangesBridgeWeekends() {
        var data = DayData()
        for d in ["2026-12-21", "2026-12-22", "2026-12-23", "2026-12-28", "2026-12-29", "2027-01-04"] {
            data.setAbsence("vacation", for: DayKey(d)!)
        }
        data.setAbsence("sick", for: DayKey("2026-12-30")!)
        data.setAbsence("vacation", for: DayKey("2026-11-02")!)  // before `from`
        // 24–26 Dec and 1 Jan are public holidays here; weekends are free anyway.
        let free: Set<String> = ["2026-12-24", "2026-12-25", "2026-12-26", "2027-01-01"]
        let ranges = data.absenceRanges(from: DayKey("2026-12-01")!, calendar: cal) { day in
            !cal.isWeekend(day) && !free.contains(day.description)
        }
        XCTAssertEqual(ranges.map(\.typeID), ["vacation", "sick", "vacation"])
        XCTAssertEqual(ranges[0].days.count, 5)
        XCTAssertEqual(ranges[0].last, DayKey("2026-12-29"))
        // The sick day in between starts a new range.
        XCTAssertEqual(ranges[2].first, DayKey("2027-01-04"))
    }

    func testDismissedDecodesTolerantly() throws {
        let old = try JSONDecoder().decode(VacationData.self, from: Data(#"{"edits":{}}"#.utf8))
        XCTAssertEqual(old.dismissedAway, [])
    }
}
