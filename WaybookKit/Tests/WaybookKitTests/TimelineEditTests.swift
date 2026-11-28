import XCTest
@testable import WaybookKit

final class TimelineEditTests: XCTestCase {
    let now = t("2026-11-16 20:00")

    func officeDay() -> DerivedTimeline {
        build([
            ev("2026-11-16 07:58", .enterPlace, place: "office", id: "a"),
            ev("2026-11-16 12:05", .exitPlace, place: "office", id: "b"),
            ev("2026-11-16 12:50", .enterPlace, place: "office", id: "c"),
            ev("2026-11-16 17:12", .exitPlace, place: "office", id: "d"),
        ], now: "2026-11-16 20:00")
    }

    func apply(_ edits: [TimelineEdit], _ overrides: Overrides = Overrides(), derived: DerivedTimeline) -> (Overrides, Timeline) {
        let (o, failures) = overrides.applying(edits, derived: derived, now: now)
        XCTAssertTrue(failures.isEmpty, "\(failures)")
        return (o, Timeline(derived: derived, overrides: o))
    }

    func testConfirmWeek() {
        let d = officeDay()
        let tl = Timeline(derived: d, overrides: Overrides())
        let week = cal.weekInterval(containing: now)
        XCTAssertEqual(tl.openItems(in: week, now: now).count, 3)
        let (_, after) = apply(tl.confirmEdits(in: week, now: now), derived: d)
        XCTAssertEqual(after.openItems(in: week, now: now).count, 0)
        XCTAssertTrue(after.segments.allSatisfy { $0.state == .confirmed })
    }

    func testEditTimeCutsNeighbours() {
        let d = officeDay()
        var morning = Timeline(derived: d, overrides: Overrides()).segments[0]
        morning.end = t("2026-11-16 12:20")  // lunch actually started later
        let (o, tl) = apply([.update(morning)], derived: d)
        XCTAssertEqual(o.segments["sa"]?.state, .edited)
        XCTAssertEqual(tl.segments.map(\.kind), [.work, .break, .work])
        XCTAssertEqual(tl.segments[1].start, t("2026-11-16 12:20"), "the break is cut around the edit")
        XCTAssertEqual(tl.segments[1].end, t("2026-11-16 12:50"))
    }

    func testDeletingAPieceSticks() {
        let d = officeDay()
        // A user segment in the middle of the morning splits the derived work segment.
        let meeting = Segment(id: "", start: t("2026-11-16 09:00"), end: t("2026-11-16 10:00"), kind: .travel,
                              state: .edited, source: .phone)
        let (o1, tl1) = apply([.add(meeting)], derived: d)
        XCTAssertEqual(tl1.segments.filter { $0.kind == .work }.count, 3)
        let piece = tl1.segments.first { $0.id == "sa.1" }!
        XCTAssertEqual(piece.start, t("2026-11-16 10:00"))

        let (o2, tl2) = apply([.delete("sa.1")], o1, derived: d)
        XCTAssertNil(tl2.segments.first { $0.start == t("2026-11-16 10:00") }, "deleted piece must not come back")
        XCTAssertNotNil(tl2.segments.first { $0.id == "sa.0" && $0.end == t("2026-11-16 09:00") })
        XCTAssertTrue(o2.deleted.contains("sa"))
    }

    func testSplitAndMerge() {
        let d = officeDay()
        let (o1, tl1) = apply([.split(id: "sa", at: t("2026-11-16 10:00"))], derived: d)
        XCTAssertEqual(tl1.segments.count, 4)
        XCTAssertEqual(tl1.segments[0].end, t("2026-11-16 10:00"))
        XCTAssertEqual(tl1.segments[1].start, t("2026-11-16 10:00"))
        XCTAssertTrue(tl1.segments[0].id.hasPrefix("u"))

        let (_, tl2) = apply([.mergeWithNext(id: tl1.segments[0].id)], o1, derived: d)
        XCTAssertEqual(tl2.segments.count, 3)
        XCTAssertEqual(tl2.segments[0].start, t("2026-11-16 07:58"))
        XCTAssertEqual(tl2.segments[0].end, t("2026-11-16 12:05"))
    }

    func testRunningSegmentsCannotBeEdited() {
        let d = build([ev("2026-11-16 08:00", .startWork, place: "office", id: "r")], now: "2026-11-16 10:00")
        var o = Overrides()
        let tl = Timeline(derived: d, overrides: o)
        XCTAssertThrowsError(try o.apply(.split(id: "sr", at: t("2026-11-16 09:00")), to: tl, now: now))
        XCTAssertThrowsError(try o.apply(.delete("sr"), to: tl, now: now))
    }

    func testWeekSummary() {
        let d = build([
            ev("2026-11-16 08:00", .startWork, place: "office"),
            ev("2026-11-16 16:00", .stop),
            ev("2026-11-20 08:00", .startHomeOffice),
            ev("2026-11-20 14:00", .stop),
            ev("2026-11-21 10:00", .startWork),
            ev("2026-11-21 11:00", .stop),
        ], now: "2026-11-22 12:00")
        let summary = Timeline(derived: d, overrides: Overrides()).weekSummary(containing: t("2026-11-18 12:00"), calendar: cal, now: t("2026-11-22 12:00"))
        XCTAssertEqual(summary.week, 47)
        XCTAssertEqual(summary.days.map(\.day.description),
                       ["2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19", "2026-11-20", "2026-11-21"])
        XCTAssertTrue(summary.days[4].isHomeOffice)
        XCTAssertTrue(summary.days[5].isWeekend)
        XCTAssertEqual(minutes(summary.totals.active), 15 * 60)
    }
}
