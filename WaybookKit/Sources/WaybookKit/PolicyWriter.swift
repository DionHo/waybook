import Foundation

/// Writes a `PolicySet` as policy.yaml (SPEC 6.2), in the template's layout and with its
/// comments, so the rules edited in the app's form stay a readable file for the PC.
/// `PolicySet.parse(write(set))` gives `set` back.
public enum PolicyWriter {
    public static func write(_ set: PolicySet) -> String {
        var out = """
        # Waybook company policy, written by the iPhone's rules editor. It can also be edited
        # as text, on the iPhone or the PC; the iPhone reads it from the backup folder
        # (Waybook/config/policy.yaml) when the app is opened. Durations: 8h, 30m, 1h30m.
        version: 1
        # Kinds of absence, in the order the iPhone offers them. The id stays fixed (days refer
        # to it); the name can change any time. A kind counts as the day's target unless it says
        # credits_target: false (e.g. a day off taken from overtime).
        absence_types:

        """
        for type in set.absenceTypes {
            var fields = ["id: \(type.id)"]
            if let name = type.name, !name.isEmpty { fields.append("name: \(quoted(name))") }
            let assumed = AbsenceType.defaults.first { $0.id == type.id }?.creditsTarget ?? true
            if type.creditsTarget != assumed { fields.append("credits_target: \(type.creditsTarget)") }
            out += "  - { \(fields.joined(separator: ", ")) }\n"
        }
        out += "policies:\n"
        for p in set.policies {
            out += policy(p)
        }
        return out
    }

    static func policy(_ p: Policy) -> String {
        let days = [2, 3, 4, 5, 6, 7, 1].filter { p.workdays.contains($0) }
            .map { ["", "sun", "mon", "tue", "wed", "thu", "fri", "sat"][$0] }
        let factor: Double
        let travel: String
        switch p.travelTime {
        case .full: (travel, factor) = ("full", 0.5)
        case .withinNormalHours: (travel, factor) = ("within_normal_hours", 0.5)
        case .passiveFactor(let f): (travel, factor) = ("passive_factor", f)
        }
        var s = """
          - valid_from: \(p.validFrom)
            week:
              target_hours: \(number(p.weeklyTarget / 3600))
              workdays: [\(days.joined(separator: ", "))]
            public_holidays: \(p.publicHolidays)          # DE-BY, DE-NW, … or DE for nationwide only
            window: { start: "\(clock(p.windowStart))", end: "\(clock(p.windowEnd))" }   # time outside is never reported
            min_night_rest: \(duration(p.minNightRest))
            daily_cap:
              default: \(duration(p.dailyCap))
              trip_without_own_driving: \(duration(p.tripCapWithoutDriving))
            breaks:

        """
        for rule in p.breaks.sorted(by: { $0.after < $1.after }) {
            s += "      - { after: \(duration(rule.after)), min: \(duration(rule.min)) }\n"
        }
        s += """
            travel_time: \(travel)              # full | within_normal_hours | passive_factor
            normal_hours: { start: "\(clock(p.normalHoursStart))", end: "\(clock(p.normalHoursEnd))" }   # for within_normal_hours
            passive_factor: \(number(factor))            # for passive_factor
            rounding: { step: \(duration(p.roundingStep)), mode: \(p.rounding.rawValue) }           # nearest | up | down
            padding_break:
              placement: [\(p.placement.map(\.rawValue).joined(separator: ", "))]
              avoid: [\(p.avoidMeetings ? "calendar_meetings" : "")]   # [] lets padding breaks cover meetings
            separate_balance:
              draw_down: { prefer: \(p.drawDown.rawValue) }             # home_office | any_workday | never
            balances_start: { date: \(p.balancesStart), overtime: \(duration(p.overtimeStart)), separate: \(duration(p.separateStart)) }

        """
        return s
    }

    /// "8h", "30m", "1h30m", "-2h15m", "0h".
    public static func duration(_ t: TimeInterval) -> String {
        let total = Int((abs(t) / 60).rounded())
        let sign = t < 0 && total > 0 ? "-" : ""
        let h = total / 60, m = total % 60
        if m == 0 { return "\(sign)\(h)h" }
        if h == 0 { return "\(sign)\(m)m" }
        return "\(sign)\(h)h\(m)m"
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// 35, 38.5, 0.25 – no trailing zeros.
    static func number(_ x: Double) -> String {
        var s = String(format: "%.4f", x)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// The YAML reader has no escapes, so a name keeps its quotes by using the other kind.
    static func quoted(_ name: String) -> String {
        name.contains("\"") ? "'\(name.replacingOccurrences(of: "'", with: "’"))'" : "\"\(name)\""
    }
}
