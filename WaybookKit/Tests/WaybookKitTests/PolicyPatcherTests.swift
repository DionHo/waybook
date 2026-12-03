import XCTest
@testable import WaybookKit

final class PolicyPatcherTests: XCTestCase {
    /// The owner's kind of file: the template with comments of their own.
    let file = PolicySet.template
        .replacingOccurrences(of: "    breaks:\n", with: "    # Betriebsvereinbarung 2024, §5\n    breaks:\n")
        .replacingOccurrences(of: "min_night_rest: 8h", with: "min_night_rest: 8h   # ArbZG §5")

    func parsed(_ text: String) -> PolicySet {
        let (set, issues) = PolicySet.parse(text)
        XCTAssertEqual(issues, [])
        return set
    }

    /// Lines of `b` that aren't in `a`.
    func changed(_ a: String, _ b: String) -> [String] {
        let old = Set(a.components(separatedBy: "\n"))
        return b.components(separatedBy: "\n").filter { !old.contains($0) }
    }

    func testOnlyChangedValuesChange() throws {
        var set = parsed(file)
        set.policies[0].weeklyTarget = 38.5 * 3600
        set.policies[0].windowStart = 5 * 60 + 30
        set.policies[0].rounding = .up
        set.policies[0].avoidMeetings = false
        set.policies[0].overtimeStart = 15 * 3600
        set.policies[0].minNightRest = 11 * 3600
        let out = try XCTUnwrap(PolicyPatcher.patch(file, to: set))
        XCTAssertEqual(parsed(out), set)
        XCTAssertEqual(out.components(separatedBy: "\n").count, file.components(separatedBy: "\n").count)
        // Every comment line is still there, in place.
        let comments = file.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        XCTAssertEqual(out.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }, comments)
        XCTAssertEqual(changed(file, out), [
            "      target_hours: 38.5",
            "    window: { start: \"05:30\", end: \"22:00\" }   # time outside is never reported",
            "    min_night_rest: 11h  # ArbZG §5",
            "    rounding: { step: 15m, mode: up }                # nearest | up | down",
            "      avoid: []                    # [] lets padding breaks cover meetings",
            "    balances_start: { date: 2026-11-30, overtime: 15h, separate: 0h }",
        ])
    }

    func testBreaksAndNewKeysAndVersions() throws {
        var set = parsed(file)
        let hour: TimeInterval = 3600, minute: TimeInterval = 60
        set.policies[0].breaks = [(after: 6 * hour, min: 40 * minute), (after: 9 * hour, min: 45 * minute)]
        var later = set.policies[0]
        later.validFrom = DayKey(year: 2027, month: 3, day: 1)
        later.weeklyTarget = 30 * 3600
        set.policies.append(later)
        let out = try XCTUnwrap(PolicyPatcher.patch(file, to: set))
        XCTAssertEqual(parsed(out), set)
        XCTAssertTrue(out.contains("    # Betriebsvereinbarung 2024, §5\n    breaks:\n      - { after: 6h, min: 40m }\n      - { after: 9h, min: 45m }\n"))
        XCTAssertTrue(out.contains("  - valid_from: 2027-03-01"))

        // And the new version away again: back to the first change only.
        var fewer = parsed(out)
        fewer.policies.removeLast()
        let back = try XCTUnwrap(PolicyPatcher.patch(out, to: fewer))
        XCTAssertEqual(parsed(back), fewer)
        XCTAssertFalse(back.contains("2027-03-01"))
    }

    func testAbsenceKindsKeepTheirLines() throws {
        var set = parsed(file)
        set.absenceTypes[1].name = "Freistellung"
        set.absenceTypes.append(AbsenceType(id: "school", name: "Berufsschule", creditsTarget: false))
        set.absenceTypes.removeAll { $0.id == "sick" }
        let out = try XCTUnwrap(PolicyPatcher.patch(file, to: set))
        XCTAssertEqual(parsed(out), set)
        XCTAssertTrue(out.contains("  - { id: vacation, name: Urlaub }\n  - { id: release, name: \"Freistellung\" }\n  - { id: school, name: \"Berufsschule\", credits_target: false }\n  # - { id: timeOff"))
    }

    func testMinimalFileGetsMissingKeys() throws {
        let minimal = """
        # my rules
        policies:
          - valid_from: 2026-01-01
            week: { target_hours: 35, workdays: [mon, tue, wed, thu, fri] }   # full time
        """
        var set = parsed(minimal)
        set.policies[0].rounding = .down
        set.policies[0].drawDown = .never
        set.policies[0].dailyCap = 9 * 3600
        let out = try XCTUnwrap(PolicyPatcher.patch(minimal, to: set))
        XCTAssertEqual(parsed(out), set)
        XCTAssertTrue(out.hasPrefix("# my rules\npolicies:\n  - valid_from: 2026-01-01\n    week: { target_hours: 35, workdays: [mon, tue, wed, thu, fri] }   # full time\n"))
        XCTAssertTrue(out.contains("    separate_balance:\n      draw_down: { prefer: never }"))
    }

    func testUnusualLayoutIsNotPatched() {
        // An inline mapping for a block the form changes inside: the file is left to the writer.
        let odd = """
        policies:
          - valid_from: 2026-01-01
            daily_cap: { default: 10h, trip_without_own_driving: 14h }
        """
        var set = parsed(odd)
        set.policies[0].dailyCap = 9 * 3600
        XCTAssertNil(PolicyPatcher.patch(odd, to: set))
        // Unchanged rules: the file as it is.
        XCTAssertEqual(PolicyPatcher.patch(odd, to: parsed(odd)), odd)
    }

    func testWindowsLineEndings() throws {
        let crlf = file.replacingOccurrences(of: "\n", with: "\r\n")
        var set = parsed(crlf)
        set.policies[0].publicHolidays = "DE-BY"
        let out = try XCTUnwrap(PolicyPatcher.patch(crlf, to: set))
        XCTAssertEqual(parsed(out), set)
        XCTAssertTrue(out.contains("public_holidays: DE-BY          # DE-BY, DE-NW, … or DE for nationwide only\r\n"))
    }
}
