import XCTest
@testable import WaybookKit

final class StoreTests: XCTestCase {
    func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("waybook-test-" + WaybookID.make())
    }

    func testRoundTripAndDeduplication() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(directory: dir)
        let e1 = ev("2026-11-16 08:00", .startWork, place: "office")
        let e2 = ev("2026-11-16 16:00", .stop)
        XCTAssertEqual(try store.append([e1, e2]).count, 2)
        XCTAssertEqual(try store.append([e1]).count, 0, "the watch may deliver an event twice")
        try store.setPlaces(allPlaces)
        try store.upsert(note: Note(id: "n1", date: t("2026-11-16 12:00"), language: "de", device: .watch,
                                    audioFile: "n1.m4a", transcriptState: .pending))
        try store.updateOverrides { $0.deleted.insert("x") }

        let reopened = try Store(directory: dir)
        XCTAssertEqual(reopened.events, [e1, e2])
        XCTAssertEqual(reopened.places, allPlaces)
        XCTAssertEqual(reopened.notes.first?.id, "n1")
        XCTAssertEqual(reopened.overrides.deleted, ["x"])
    }

    func testTornLastLineIsSkipped() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(directory: dir)
        try store.append([ev("2026-11-16 08:00", .startWork)])
        let url = dir.appendingPathComponent("events.jsonl")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"id\":\"brok".utf8))
        try handle.close()
        XCTAssertEqual(try Store(directory: dir).events.count, 1)
    }
}

final class StatusProjectorTests: XCTestCase {
    func snapshot(events: [JournalEvent], now: String) -> WatchSnapshot {
        let d = build(events, now: now)
        return WatchSnapshot.make(timeline: Timeline(derived: d, overrides: Overrides()), events: events,
                                  places: allPlaces, notes: [], calendar: cal, now: t(now))
    }

    func testSnapshotTotalsExcludeRunningSegment() {
        let events = [
            ev("2026-11-16 08:05", .enterPlace, place: "office"),
            ev("2026-11-16 12:10", .exitPlace, place: "office"),
            ev("2026-11-16 12:40", .enterPlace, place: "office"),
        ]
        let s = snapshot(events: events, now: "2026-11-16 14:20")
        XCTAssertEqual(minutes(s.todayCompleted), 4 * 60 + 5)
        XCTAssertEqual(s.current?.start, t("2026-11-16 12:40"))
        let status = StatusProjector.project(snapshot: s, localEvents: [], calendar: cal, now: t("2026-11-16 14:20"))
        XCTAssertEqual(minutes(status.today(at: t("2026-11-16 14:20"))), 5 * 60 + 45)
        XCTAssertFalse(status.hasUnsyncedEvents)
    }

    func testDayWithoutPhone() {
        // Phone snapshot from Tuesday evening; Wednesday the phone stays at home.
        let tuesday = [ev("2026-11-17 08:00", .startWork, place: "office"), ev("2026-11-17 16:00", .stop)]
        let s = snapshot(events: tuesday, now: "2026-11-17 20:00")
        let wednesday = [
            ev("2026-11-18 07:58", .startWork, place: "office", device: .watch),
            ev("2026-11-18 12:00", .pause, device: .watch),
            ev("2026-11-18 12:45", .resume, device: .watch),
        ]
        let status = StatusProjector.project(snapshot: s, localEvents: tuesday + wednesday, calendar: cal,
                                             now: t("2026-11-18 14:00"))
        XCTAssertTrue(status.hasUnsyncedEvents)
        XCTAssertEqual(status.current?.kind, .work)
        XCTAssertEqual(status.current?.placeID, "office")
        XCTAssertEqual(minutes(status.today(at: t("2026-11-18 14:00"))), 4 * 60 + 2 + 75)
        XCTAssertEqual(minutes(status.week(at: t("2026-11-18 14:00"))), 8 * 60 + 4 * 60 + 2 + 75)
        XCTAssertEqual(status.placeName("office"), "Office")
    }

    func testWatchWithoutAnySnapshot() {
        let events = [ev("2026-11-18 07:58", .startWork, device: .watch), ev("2026-11-18 09:58", .stop, device: .watch)]
        let status = StatusProjector.project(snapshot: nil, localEvents: events, calendar: cal, now: t("2026-11-18 10:00"))
        XCTAssertNil(status.current)
        XCTAssertEqual(minutes(status.todayCompleted), 120)
    }

    func testTimerReferenceShowsTodayTotal() {
        let s = snapshot(events: [
            ev("2026-11-16 08:00", .startWork), ev("2026-11-16 12:00", .stop), ev("2026-11-16 13:00", .startWork),
        ], now: "2026-11-16 14:00")
        let status = StatusProjector.project(snapshot: s, localEvents: [], calendar: cal, now: t("2026-11-16 14:00"))
        let ref = status.todayTimerReference!
        XCTAssertEqual(minutes(t("2026-11-16 14:00").timeIntervalSince(ref)), 5 * 60)
    }
}
