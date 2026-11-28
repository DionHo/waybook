import XCTest
@testable import WaybookKit

/// The shared contract with the PC companion: fixtures/worklog/*.log must parse to the
/// matching .json here and in the companion's Rust tests (companion/src-tauri).
final class FixtureTests: XCTestCase {
    struct FixtureLog: Codable, Equatable {
        struct Place: Codable, Equatable {
            var id: String
            var name: String
            var kind: String
            var lat: Double?
            var lon: Double?
            var radius: Double?
        }
        struct Trip: Codable, Equatable {
            var id: String?
            var start: String
            var end: String?
            var state: String?
        }
        struct Segment: Codable, Equatable {
            var id: String?
            var start: String
            var end: String?
            var kind: String
            var at: String?
            var transport: String?
            var driver: Bool?
            var label: String?
            var state: String?
            var source: String?
        }
        struct Note: Codable, Equatable {
            var id: String?
            var at: String
            var lang: String
            var text: String
        }
        var version: Int
        var timezone: String?
        var exportedBy: String?
        var exportedAtUnix: Int?
        var places: [Place]
        var trips: [Trip]
        var segments: [Segment]
        var notes: [Note]
        var deletions: [String]
        var issueLines: [Int]
    }

    static var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../fixtures/worklog").standardized
    }

    func testWorkLogFixtures() throws {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: Self.fixtures.path) else {
            throw XCTSkip("fixtures/ not mounted")
        }
        let logs = names.filter { $0.hasSuffix(".log") }.sorted()
        XCTAssertFalse(logs.isEmpty)
        for name in logs {
            let text = try String(contentsOf: Self.fixtures.appendingPathComponent(name), encoding: .utf8)
            let jsonURL = Self.fixtures.appendingPathComponent(name.replacingOccurrences(of: ".log", with: ".json"))
            let expected = try JSONDecoder().decode(FixtureLog.self, from: Data(contentsOf: jsonURL))
            let (log, issues) = WorkLogParser(fallbackTimeZone: TimeZone(identifier: "UTC")!).parse(text)
            XCTAssertEqual(mirror(log, issues: issues), expected, name)
        }
    }

    func testDescriptionFixtures() throws {
        let url = Self.fixtures.deletingLastPathComponent().appendingPathComponent("descriptions/cases.json")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("fixtures/ not mounted") }
        struct Piece: Decodable, Equatable { var start: String?; var end: String?; var text: String }
        struct Case: Decodable { var at: String; var text: String; var pieces: [Piece] }
        let berlin = WaybookCalendar(timeZone: TimeZone(identifier: "Europe/Berlin")!)
        func date(_ s: String) -> Date {
            let day = DayKey(String(s.prefix(10)))!
            let hm = s.suffix(5).split(separator: ":").map { Int($0)! }
            return berlin.date(day, hour: hm[0], minute: hm[1])
        }
        func text(_ d: Date?) -> String? {
            guard let d else { return nil }
            let m = berlin.minutesSinceMidnight(d)
            return "\(berlin.dayKey(d))T" + String(format: "%02d:%02d", m / 60, m % 60)
        }
        for c in try JSONDecoder().decode([Case].self, from: data) {
            let got = DescriptionTimes.pieces(c.text, at: date(c.at), calendar: berlin)
                .map { Piece(start: text($0.start), end: text($0.end), text: $0.text) }
            XCTAssertEqual(got, c.pieces, c.text)
        }
    }

    func mirror(_ log: WorkLog, issues: [LogIssue]) -> FixtureLog {
        let tz = log.timeZoneID.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "UTC")!
        let cal = WaybookCalendar(timeZone: tz)
        func t(_ d: Date?) -> String? {
            guard let d else { return nil }
            let m = cal.minutesSinceMidnight(d)
            return "\(cal.dayKey(d))T" + String(format: "%02d:%02d", m / 60, m % 60)
        }
        return FixtureLog(
            version: log.version, timezone: log.timeZoneID, exportedBy: log.exportedBy,
            exportedAtUnix: log.exportedAt.map { Int($0.timeIntervalSince1970) },
            places: log.places.map { .init(id: $0.id, name: $0.name, kind: $0.kind.rawValue,
                                           lat: $0.latitude, lon: $0.longitude, radius: $0.radius) },
            trips: log.trips.map { .init(id: $0.id, start: t($0.start)!, end: t($0.end), state: $0.state?.rawValue) },
            segments: log.segments.map { .init(id: $0.id, start: t($0.start)!, end: t($0.end), kind: $0.kind.rawValue,
                                               at: $0.placeID, transport: $0.transport?.rawValue, driver: $0.drove,
                                               label: $0.label, state: $0.state?.rawValue, source: $0.source?.rawValue) },
            notes: log.notes.map { .init(id: $0.id, at: t($0.date)!, lang: $0.language, text: $0.text) },
            deletions: log.deletions, issueLines: issues.map(\.line))
    }
}
