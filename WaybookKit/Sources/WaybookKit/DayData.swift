import Foundation

/// A kind of absence (policy.yaml `absence_types`). Days refer to it by id, so renaming it
/// keeps past days as they were.
public struct AbsenceType: Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    /// nil for the built-in kinds: the app shows its own translated name.
    public var name: String?
    /// Whether the day counts as its target. false for a day off taken from overtime.
    public var creditsTarget: Bool

    public init(id: String, name: String? = nil, creditsTarget: Bool = true) {
        self.id = id
        self.name = name
        self.creditsTarget = creditsTarget
    }

    /// Without `absence_types` in policy.yaml.
    public static let defaults = [
        AbsenceType(id: "vacation"),
        AbsenceType(id: "sick"),
        AbsenceType(id: "timeOff", creditsTarget: false),
        AbsenceType(id: "other"),
    ]
}

/// What to do with work on a weekend or public holiday (SPEC 6.2 step 2).
public enum WeekendChoice: String, Codable, CaseIterable, Sendable {
    case reportAsIs, toSeparate, leaveOut
}

/// The user's per-day decisions for the employer version.
public struct DayDecision: Codable, Equatable, Sendable {
    public var weekend: WeekendChoice?
    /// The draw-down proposal: true accepted, false refused, nil not answered yet (A3).
    public var drawDown: Bool?
    /// Where the policy break starts, if the user moved it.
    public var paddingStart: Date?
    /// Hours moved on this day from the overtime balance (Gleitzeit) to registered overtime
    /// ("Angemeldete Überstunden"), so it's clear they are no longer flexitime.
    public var registeredOvertime: TimeInterval?

    public init(weekend: WeekendChoice? = nil, drawDown: Bool? = nil, paddingStart: Date? = nil,
                registeredOvertime: TimeInterval? = nil) {
        self.weekend = weekend
        self.drawDown = drawDown
        self.paddingStart = paddingStart
        self.registeredOvertime = registeredOvertime
    }

    var isEmpty: Bool { weekend == nil && drawDown == nil && paddingStart == nil && registeredOvertime == nil }
}

/// Absences and decisions, keyed by "yyyy-MM-dd".
public struct DayData: Codable, Equatable, Sendable {
    /// Day → absence type id.
    public var absences: [String: String]
    public var decisions: [String: DayDecision]
    /// "Remember my choice": applies to every weekend/holiday without its own decision.
    public var weekendDefault: WeekendChoice?
    /// Days that already got their presumed lunch break (`LunchBreak`), so a deleted one stays
    /// deleted.
    public var lunchOffered: Set<String>

    public init(absences: [String: String] = [:], decisions: [String: DayDecision] = [:],
                weekendDefault: WeekendChoice? = nil, lunchOffered: Set<String> = []) {
        self.absences = absences
        self.decisions = decisions
        self.weekendDefault = weekendDefault
        self.lunchOffered = lunchOffered
    }

    public func absence(_ day: DayKey) -> String? { absences[day.description] }

    public func decision(_ day: DayKey) -> DayDecision { decisions[day.description] ?? DayDecision() }

    public mutating func setAbsence(_ typeID: String?, for day: DayKey) {
        absences[day.description] = typeID
    }

    public mutating func update(_ day: DayKey, _ change: (inout DayDecision) -> Void) {
        var d = decision(day)
        change(&d)
        decisions[day.description] = d.isEmpty ? nil : d
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        absences = (try? c.decodeIfPresent([String: String].self, forKey: .absences)) ?? [:]
        decisions = (try? c.decodeIfPresent([String: DayDecision].self, forKey: .decisions)) ?? [:]
        weekendDefault = try? c.decodeIfPresent(WeekendChoice.self, forKey: .weekendDefault)
        lunchOffered = (try? c.decodeIfPresent(Set<String>.self, forKey: .lunchOffered)) ?? []
    }
}
