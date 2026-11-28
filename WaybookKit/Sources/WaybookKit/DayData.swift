import Foundation

public enum AbsenceKind: String, Codable, CaseIterable, Sendable {
    /// vacation, sick and other (special leave) credit the day's target; timeOff is a day off
    /// taken from the overtime balance, so the target stays due.
    case vacation, sick, timeOff, other

    public var creditsTarget: Bool { self != .timeOff }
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

    public init(weekend: WeekendChoice? = nil, drawDown: Bool? = nil, paddingStart: Date? = nil) {
        self.weekend = weekend
        self.drawDown = drawDown
        self.paddingStart = paddingStart
    }

    var isEmpty: Bool { weekend == nil && drawDown == nil && paddingStart == nil }
}

/// Absences and decisions, keyed by "yyyy-MM-dd".
public struct DayData: Codable, Equatable, Sendable {
    public var absences: [String: AbsenceKind]
    public var decisions: [String: DayDecision]
    /// "Remember my choice": applies to every weekend/holiday without its own decision.
    public var weekendDefault: WeekendChoice?

    public init(absences: [String: AbsenceKind] = [:], decisions: [String: DayDecision] = [:],
                weekendDefault: WeekendChoice? = nil) {
        self.absences = absences
        self.decisions = decisions
        self.weekendDefault = weekendDefault
    }

    public func absence(_ day: DayKey) -> AbsenceKind? { absences[day.description] }

    public func decision(_ day: DayKey) -> DayDecision { decisions[day.description] ?? DayDecision() }

    public mutating func setAbsence(_ kind: AbsenceKind?, for day: DayKey) {
        absences[day.description] = kind
    }

    public mutating func update(_ day: DayKey, _ change: (inout DayDecision) -> Void) {
        var d = decision(day)
        change(&d)
        decisions[day.description] = d.isEmpty ? nil : d
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        absences = (try? c.decodeIfPresent([String: AbsenceKind].self, forKey: .absences)) ?? [:]
        decisions = (try? c.decodeIfPresent([String: DayDecision].self, forKey: .decisions)) ?? [:]
        weekendDefault = try? c.decodeIfPresent(WeekendChoice.self, forKey: .weekendDefault)
    }
}
