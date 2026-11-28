import XCTest
@testable import WaybookKit

final class TimelineBuilderTests: XCTestCase {
    func testOfficeDayFromGeofenceWithLunchOutside() {
        let events = [
            ev("2026-11-16 07:58", .enterPlace, place: "office"),
            ev("2026-11-16 12:05", .exitPlace, place: "office"),
            ev("2026-11-16 12:50", .enterPlace, place: "office"),
            ev("2026-11-16 17:12", .exitPlace, place: "office"),
        ]
        let d = build(events, now: "2026-11-16 20:00")
        XCTAssertEqual(d.segments.map(\.kind), [.work, .break, .work])
        XCTAssertEqual(d.segments.map(\.state), [.detected, .detected, .detected])
        XCTAssertEqual(d.segments[1].start, t("2026-11-16 12:05"))
        XCTAssertEqual(d.segments[1].end, t("2026-11-16 12:50"))
        let totals = Timeline(derived: d, overrides: Overrides()).totals(in: cal.dayInterval(DayKey("2026-11-16")!), now: t("2026-11-16 20:00"))
        XCTAssertEqual(minutes(totals.work), 4 * 60 + 7 + 4 * 60 + 22)
        XCTAssertEqual(minutes(totals.breaks), 45)
    }

    func testManualHomeOfficeWithPauseAndResume() {
        let events = [
            ev("2026-11-20 07:52", .startHomeOffice),
            ev("2026-11-20 12:00", .pause, device: .watch),
            ev("2026-11-20 12:30", .resume, device: .watch),
            ev("2026-11-20 14:50", .stop),
        ]
        let d = build(events, now: "2026-11-20 18:00")
        XCTAssertEqual(d.segments.map(\.kind), [.work, .break, .work])
        XCTAssertTrue(d.segments.allSatisfy { $0.state == .confirmed })
        XCTAssertTrue(d.segments[0].isHomeOffice)
        XCTAssertTrue(d.segments[2].isHomeOffice, "resume goes back to home office")
        XCTAssertEqual(d.segments[1].source, .watch)
        let tl = Timeline(derived: d, overrides: Overrides())
        let totals = tl.totals(in: cal.dayInterval(DayKey("2026-11-20")!), now: t("2026-11-20 18:00"))
        XCTAssertEqual(minutes(totals.active), 6 * 60 + 28)
        XCTAssertTrue(tl.isHomeOfficeDay(cal.dayInterval(DayKey("2026-11-20")!), now: t("2026-11-20 18:00")))
    }

    func testManualStartWinsOverGeofence() {
        let events = [
            ev("2026-11-19 07:50", .startWork, place: "office", device: .watch),
            ev("2026-11-19 07:58", .enterPlace, place: "office"),
            ev("2026-11-19 17:12", .exitPlace, place: "office"),
        ]
        let d = build(events, now: "2026-11-19 18:00")
        XCTAssertEqual(d.segments.count, 1)
        XCTAssertEqual(d.segments[0].start, t("2026-11-19 07:50"))
        XCTAssertEqual(d.segments[0].end, t("2026-11-19 17:12"))
        XCTAssertEqual(d.segments[0].state, .detected, "the end came from the geofence")
    }

    func testTripWithTravelAndWork() {
        let events = [
            ev("2026-11-17 05:31", .startTrip),
            ev("2026-11-17 08:31", .startWork, place: "cust-wob"),
            ev("2026-11-17 12:15", .pause),
            ev("2026-11-17 12:45", .resume),
            ev("2026-11-17 18:02", .startTravel),
            ev("2026-11-17 21:04", .endTrip),
        ]
        let d = build(events, now: "2026-11-17 22:00")
        XCTAssertEqual(d.segments.map(\.kind), [.travel, .work, .break, .work, .travel])
        XCTAssertEqual(d.trips.count, 1)
        XCTAssertEqual(d.trips[0].start, t("2026-11-17 05:31"))
        XCTAssertEqual(d.trips[0].end, t("2026-11-17 21:04"))
        let totals = Timeline(derived: d, overrides: Overrides()).totals(in: cal.dayInterval(DayKey("2026-11-17")!), now: t("2026-11-17 22:00"))
        XCTAssertEqual(minutes(totals.active), 15 * 60 + 3)
    }

    func testForgottenStopIsClosedAtTwentyTwoHundred() {
        let events = [ev("2026-11-18 08:00", .startWork, place: "office")]
        let running = build(events, now: "2026-11-18 23:30")
        XCTAssertNil(running.segments[0].end, "still the same day: keeps running")

        let nextDay = build(events, now: "2026-11-19 07:00")
        XCTAssertEqual(nextDay.segments[0].end, t("2026-11-18 22:00"))
        XCTAssertEqual(nextDay.segments[0].state, .detected)

        let withNextEvent = build(events + [ev("2026-11-19 08:00", .startWork, place: "office")], now: "2026-11-19 09:00")
        XCTAssertEqual(withNextEvent.segments.count, 2)
        XCTAssertEqual(withNextEvent.segments[0].end, t("2026-11-18 22:00"))
        XCTAssertNil(withNextEvent.segments[1].end)
    }

    func testPauseOutsideTheBuildingResumesOnReturn() {
        let events = [
            ev("2026-11-16 08:00", .enterPlace, place: "office"),
            ev("2026-11-16 12:00", .pause),
            ev("2026-11-16 12:05", .exitPlace, place: "office"),
            ev("2026-11-16 12:40", .enterPlace, place: "office"),
            ev("2026-11-16 17:00", .exitPlace, place: "office"),
        ]
        let d = build(events, now: "2026-11-16 18:00")
        XCTAssertEqual(d.segments.map(\.kind), [.work, .break, .work])
        XCTAssertEqual(d.segments[1].end, t("2026-11-16 12:40"))
    }

    func testSegmentIdsAreStableAcrossRebuilds() {
        let events = [
            ev("2026-11-16 08:00", .enterPlace, place: "office", id: "e1"),
            ev("2026-11-16 17:00", .exitPlace, place: "office", id: "e2"),
        ]
        let a = build(events, now: "2026-11-16 18:00")
        let b = build(events.reversed(), now: "2026-11-16 19:00")
        XCTAssertEqual(a.segments.map(\.id), ["se1"])
        XCTAssertEqual(a, b)
    }

    func testHomeGeofenceStartsNothing() {
        let d = build([ev("2026-11-16 18:00", .enterPlace, place: "home")], now: "2026-11-16 19:00")
        XCTAssertTrue(d.segments.isEmpty)
    }
}
