import XCTest
@testable import WaybookKit

final class PolicyWriterTests: XCTestCase {
    func testTemplateRoundTrip() {
        let (set, issues) = PolicySet.parse(PolicySet.template)
        XCTAssertEqual(issues, [])
        let text = PolicyWriter.write(set)
        let (again, problems) = PolicySet.parse(text)
        XCTAssertEqual(problems, [])
        XCTAssertEqual(again, set)
    }

    func testEverythingChangedRoundTrips() {
        var a = Policy()
        a.validFrom = DayKey(year: 2026, month: 1, day: 1)
        a.weeklyTarget = 38.5 * 3600
        a.workdays = [2, 3, 4, 5]
        a.publicHolidays = "DE-BY"
        a.windowStart = 5 * 60 + 30
        a.windowEnd = 21 * 60
        a.minNightRest = 11 * 3600
        a.dailyCap = 9.5 * 3600
        a.tripCapWithoutDriving = 13 * 3600
        let hour: TimeInterval = 3600, minute: TimeInterval = 60
        a.breaks = [(after: 6 * hour, min: 40 * minute), (after: 9 * hour, min: 45 * minute), (after: 11 * hour, min: 60 * minute)]
        a.travelTime = .passiveFactor(0.75)
        a.normalHoursStart = 8 * 60
        a.normalHoursEnd = 17 * 60 + 30
        a.roundingStep = 5 * 60
        a.rounding = .up
        a.placement = [.longestStill, .beforeReturn]
        a.avoidMeetings = false
        a.drawDown = .never
        a.balancesStart = DayKey(year: 2026, month: 12, day: 1)
        a.overtimeStart = -(2 * 3600 + 15 * 60)
        a.separateStart = 30 * 60
        var b = Policy()
        b.validFrom = DayKey(year: 2027, month: 3, day: 1)
        b.travelTime = .withinNormalHours
        let types = [AbsenceType(id: "vacation", name: "Urlaub"), AbsenceType(id: "release", name: "Freistellungstag: halb, ganz"),
                     AbsenceType(id: "timeOff", name: "Überstundenabbau"), AbsenceType(id: "sick"),
                     AbsenceType(id: "school", name: "Berufsschule \"Block\"", creditsTarget: false)]
        let set = PolicySet([b, a], absenceTypes: types)

        let text = PolicyWriter.write(set)
        let (again, problems) = PolicySet.parse(text)
        XCTAssertEqual(problems, [])
        XCTAssertEqual(again, set)
        XCTAssertTrue(text.contains("overtime: -2h15m"))
        XCTAssertTrue(text.contains("target_hours: 38.5"))
        XCTAssertTrue(text.contains("avoid: []"))
    }

    func testDurations() {
        XCTAssertEqual(PolicyWriter.duration(0), "0h")
        XCTAssertEqual(PolicyWriter.duration(30 * 60), "30m")
        XCTAssertEqual(PolicyWriter.duration(90 * 60), "1h30m")
        XCTAssertEqual(PolicyWriter.duration(-8 * 3600), "-8h")
    }
}
