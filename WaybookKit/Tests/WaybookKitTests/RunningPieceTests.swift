import XCTest
@testable import WaybookKit

/// The owner's 2026-12-17: the presumed lunch break cut the running work entry in two, the
/// morning piece was confirmed while the afternoon still ran, and from then on neither
/// leaving the office nor Pause or Stop ended the afternoon.
final class RunningPieceTests: XCTestCase {
    let arrive = ev("2026-11-16 07:59", .enterPlace, place: "office", id: "a")
    let lunch = Segment(id: "lunch-2026-11-16", start: t("2026-11-16 12:00"), end: t("2026-11-16 12:30"),
                        kind: .break, placeID: "office", state: .detected, source: .phone)

    /// Overrides after confirming the morning while the afternoon runs.
    func confirmedMorning() -> Overrides {
        var o = Overrides()
        o.segments[lunch.id] = lunch
        let derived = build([arrive], now: "2026-11-16 15:00")
        let tl = Timeline(derived: derived, overrides: o)
        XCTAssertEqual(tl.segments.map(\.id), ["sa", lunch.id, "sa.1"])
        XCTAssertTrue(tl.segments[2].isRunning)
        let (after, failures) = o.applying([.confirm(["sa"])], derived: derived, now: t("2026-11-16 15:00"))
        XCTAssertTrue(failures.isEmpty)
        XCTAssertNil(after.segments["sa.1"]?.end, "the afternoon was copied while it ran")
        return after
    }

    func testLeavingEndsTheCopiedPiece() {
        let o = confirmedMorning()
        let derived = build([arrive, ev("2026-11-16 17:41", .exitPlace, place: "office", id: "b")], now: "2026-11-17 09:00")
        let tl = Timeline(derived: derived, overrides: o)
        XCTAssertNil(tl.running)
        XCTAssertEqual(tl.segments.map(\.id), ["sa.0", lunch.id, "sa.1"])
        XCTAssertEqual(tl.segments[2].end, t("2026-11-16 17:41"))
        XCTAssertEqual(tl.segments[0].state, .confirmed)
        XCTAssertEqual(tl.segments[2].state, .detected, "still to be looked at")
    }

    func testPauseAndStopWorkOnTheCopiedPiece() {
        let o = confirmedMorning()
        let paused = build([arrive, ev("2026-11-16 16:00", .pause, id: "p")], now: "2026-11-16 16:10")
        var tl = Timeline(derived: paused, overrides: o)
        XCTAssertEqual(tl.segments.first { $0.id == "sa.1" }?.end, t("2026-11-16 16:00"))
        XCTAssertEqual(tl.running?.kind, .break)

        let stopped = build([arrive, ev("2026-11-16 16:00", .pause, id: "p"), ev("2026-11-16 16:20", .stop, id: "s")],
                            now: "2026-11-16 16:30")
        tl = Timeline(derived: stopped, overrides: o)
        XCTAssertNil(tl.running)
    }

    func testCopiedPieceStillRunsWhileItsSegmentRuns() {
        let o = confirmedMorning()
        let tl = Timeline(derived: build([arrive], now: "2026-11-16 16:00"), overrides: o)
        XCTAssertEqual(tl.running?.id, "sa.1")
        XCTAssertEqual(tl.segments.count, 3, "no derived remainder next to the copy")
    }

    func testStopEndsAnOpenOverrideEvenWithoutItsSegment() {
        // Should the derived segment ever be gone, Stop still ends what the user sees.
        var o = Overrides()
        o.segments["sx.1"] = Segment(id: "sx.1", start: t("2026-11-16 12:30"), end: nil, kind: .work,
                                     placeID: "office", state: .detected, source: .geofence)
        o.segments["sy"] = Segment(id: "sy", start: t("2026-11-16 18:00"), end: nil, kind: .work,
                                   placeID: "office", state: .detected, source: .geofence)
        XCTAssertTrue(o.endRunning(at: t("2026-11-16 17:00")))
        XCTAssertEqual(o.segments["sx.1"]?.end, t("2026-11-16 17:00"))
        XCTAssertNil(o.segments["sy"]?.end, "starts after the stop: left alone")
        XCTAssertFalse(o.endRunning(at: t("2026-11-16 17:30")))
        XCTAssertEqual(Timeline(derived: DerivedTimeline(), overrides: o).running?.id, "sy")
    }
}
