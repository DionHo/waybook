import XCTest
@testable import WaybookKit

/// Taps that switch between work, home office and travel within two minutes were slips and
/// fold into one entry of the last tap's kind (owner's wish, 2026-12-07).
final class QuickSwitchTests: XCTestCase {
    private func tap(_ time: String, plus seconds: TimeInterval = 0, _ kind: EventKind, place: String? = nil,
                     device: DeviceKind = .watch, id: String) -> JournalEvent {
        JournalEvent(id: id, date: t(time).addingTimeInterval(seconds), kind: kind, device: device, placeID: place)
    }

    func testWorkThenHomeOfficeWithinTwoMinutesIsOneHomeOfficeEntry() {
        let events = [
            tap("2026-12-07 08:00", .startWork, place: "office", id: "a"),
            tap("2026-12-07 08:01", plus: 30, .startHomeOffice, id: "b"),
            tap("2026-12-07 12:00", .stop, id: "c"),
        ]
        let d = build(events, now: "2026-12-07 13:00")
        XCTAssertEqual(d.segments.count, 1)
        XCTAssertEqual(d.segments[0].id, "sb", "the last tap names the entry")
        XCTAssertTrue(d.segments[0].isHomeOffice)
        XCTAssertEqual(d.segments[0].start, t("2026-12-07 08:00"))
        XCTAssertEqual(d.segments[0].end, t("2026-12-07 12:00"))
    }

    func testEachStepCountsFromTheLastTap() {
        // 1.5 min apart each, 3 min from the first tap to the last.
        let events = [
            tap("2026-12-07 08:00", .startHomeOffice, id: "a"),
            tap("2026-12-07 08:01", plus: 30, .startWork, place: "office", id: "b"),
            tap("2026-12-07 08:03", .startHomeOffice, id: "c"),
        ]
        let d = build(events, now: "2026-12-07 09:00")
        XCTAssertEqual(d.segments.map(\.id), ["sc"])
        XCTAssertTrue(d.segments[0].isHomeOffice)
        XCTAssertEqual(d.segments[0].start, t("2026-12-07 08:00"))
    }

    func testASwitchAfterTwoMinutesIsReal() {
        let events = [
            tap("2026-12-07 08:00", .startWork, place: "office", id: "a"),
            tap("2026-12-07 08:02", plus: 1, .startHomeOffice, id: "b"),
        ]
        let d = build(events, now: "2026-12-07 09:00")
        XCTAssertEqual(d.segments.map(\.id), ["sa", "sb"])
        XCTAssertEqual(d.segments[0].end, d.segments[1].start)
    }

    func testDetectedWorkIsNotFolded() {
        let events = [
            ev("2026-12-07 08:00", .enterPlace, place: "office"),
            tap("2026-12-07 08:01", .startHomeOffice, id: "b"),
        ]
        let d = build(events, now: "2026-12-07 09:00")
        XCTAssertEqual(d.segments.count, 2, "only taps correct taps; a geofence entry stays")
    }

    func testPauseIsNotFolded() {
        let events = [
            tap("2026-12-07 08:00", .startWork, place: "office", id: "a"),
            tap("2026-12-07 08:01", .pause, id: "b"),
            tap("2026-12-07 08:02", .resume, id: "c"),
        ]
        let d = build(events, now: "2026-12-07 09:00")
        XCTAssertEqual(d.segments.map(\.kind), [.work, .break, .work])
    }

    func testWatchProjectionFoldsOntoThePhonesRunningEntry() {
        let phone = [tap("2026-12-07 08:00", .startWork, place: "office", device: .phone, id: "a")]
        let s = WatchSnapshot.make(timeline: Timeline(derived: build(phone, now: "2026-12-07 08:01"), overrides: Overrides()),
                                   events: phone, places: allPlaces, notes: [], calendar: cal, now: t("2026-12-07 08:01"))
        let watch = [tap("2026-12-07 08:01", plus: 20, .startHomeOffice, id: "b")]
        let status = StatusProjector.project(snapshot: s, localEvents: watch, calendar: cal, now: t("2026-12-07 08:30"))
        XCTAssertTrue(status.current?.isHomeOffice ?? false)
        XCTAssertEqual(status.current?.start, t("2026-12-07 08:00"))
        XCTAssertEqual(minutes(status.today(at: t("2026-12-07 08:30"))), 30)
    }
}
