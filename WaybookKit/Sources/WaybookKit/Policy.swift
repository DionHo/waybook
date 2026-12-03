import Foundation

/// The company rules for the employer version (SPEC 6.1). Defaults are the confirmed ones;
/// policy.yaml can change any of them, per `valid_from` date.
public struct Policy: Equatable, Sendable {
    public enum TravelTime: Equatable, Sendable {
        /// All travel counts as work time.
        case full
        /// Travel outside the normal hours doesn't count.
        case withinNormalHours
        /// Travel as a passenger counts with this factor; driving counts fully.
        case passiveFactor(Double)
    }

    public enum Rounding: String, Equatable, Sendable { case nearest, up, down }

    public enum Placement: String, CaseIterable, Equatable, Sendable {
        case beforeReturn = "before_return"
        case longestStill = "longest_still"
        case afterRealBreak = "after_real_break"
    }

    public enum DrawDownDays: String, Equatable, Sendable {
        case homeOffice = "home_office"
        case anyWorkday = "any_workday"
        case never
    }

    public var validFrom: DayKey = DayKey(year: 2000, month: 1, day: 1)
    public var weeklyTarget: TimeInterval = 35 * 3600
    /// Calendar weekdays (1 = Sunday … 7 = Saturday).
    public var workdays: Set<Int> = [2, 3, 4, 5, 6]
    /// "DE-NI": Germany, Niedersachsen. "DE" = nationwide holidays only.
    public var publicHolidays = "DE-NI"
    /// Minutes after midnight.
    public var windowStart = 6 * 60
    public var windowEnd = 22 * 60
    public var minNightRest: TimeInterval = 8 * 3600
    public var dailyCap: TimeInterval = 10 * 3600
    public var tripCapWithoutDriving: TimeInterval = 14 * 3600
    /// Minimum total break once active time exceeds `after`.
    public var breaks: [(after: TimeInterval, min: TimeInterval)] = [(6 * 3600, 30 * 60), (9 * 3600, 45 * 60)]
    public var travelTime: TravelTime = .full
    public var normalHoursStart = 7 * 60
    public var normalHoursEnd = 18 * 60
    public var roundingStep: TimeInterval = 15 * 60
    public var rounding: Rounding = .nearest
    public var placement: [Placement] = [.beforeReturn, .longestStill, .afterRealBreak]
    /// `avoid: [calendar_meetings]`: padding breaks wrap around meetings.
    public var avoidMeetings = true
    public var drawDown: DrawDownDays = .homeOffice
    public var balancesStart = DayKey(year: 2026, month: 11, day: 30)
    public var overtimeStart: TimeInterval = 14 * 3600
    public var separateStart: TimeInterval = 0

    public init() {}

    public var dailyTarget: TimeInterval { workdays.isEmpty ? 0 : weeklyTarget / Double(workdays.count) }

    public func requiredBreak(forActive active: TimeInterval) -> TimeInterval {
        breaks.filter { active > $0.after }.map(\.min).max() ?? 0
    }

    public static func == (a: Policy, b: Policy) -> Bool {
        a.validFrom == b.validFrom && a.weeklyTarget == b.weeklyTarget && a.workdays == b.workdays
            && a.publicHolidays == b.publicHolidays && a.windowStart == b.windowStart && a.windowEnd == b.windowEnd
            && a.minNightRest == b.minNightRest && a.dailyCap == b.dailyCap
            && a.tripCapWithoutDriving == b.tripCapWithoutDriving
            && a.breaks.map(\.after) == b.breaks.map(\.after) && a.breaks.map(\.min) == b.breaks.map(\.min)
            && a.travelTime == b.travelTime && a.normalHoursStart == b.normalHoursStart
            && a.normalHoursEnd == b.normalHoursEnd && a.roundingStep == b.roundingStep && a.rounding == b.rounding
            && a.placement == b.placement && a.avoidMeetings == b.avoidMeetings
            && a.drawDown == b.drawDown && a.balancesStart == b.balancesStart
            && a.overtimeStart == b.overtimeStart && a.separateStart == b.separateStart
    }
}

/// All policy versions; the one in force on a day is the latest with `validFrom <= day`.
public struct PolicySet: Equatable, Sendable {
    public var policies: [Policy]
    /// The kinds of absence on offer, in this order. Not versioned: days keep their type id.
    public var absenceTypes: [AbsenceType]

    public init(_ policies: [Policy] = [Policy()], absenceTypes: [AbsenceType] = AbsenceType.defaults) {
        self.policies = policies.isEmpty ? [Policy()] : policies.sorted { $0.validFrom < $1.validFrom }
        self.absenceTypes = absenceTypes.isEmpty ? AbsenceType.defaults : absenceTypes
    }

    /// A type a day refers to. One no longer configured still resolves: a built-in one as
    /// built in, any other by its id, counting as the target.
    public func absenceType(_ id: String) -> AbsenceType {
        absenceTypes.first { $0.id == id }
            ?? AbsenceType.defaults.first { $0.id == id }
            ?? AbsenceType(id: id, name: id)
    }

    public func policy(for day: DayKey) -> Policy {
        policies.last { $0.validFrom <= day } ?? policies[0]
    }

    /// Balances count from the earliest start any version names.
    public var balancesStart: DayKey { policies.map(\.balancesStart).min() ?? policies[0].balancesStart }

    /// Reads policy.yaml. Problems are listed with line numbers; what can be read is used and
    /// the rest keeps its default.
    public static func parse(_ text: String) -> (PolicySet, [LogIssue]) {
        var issues: [LogIssue] = []
        let root: YNode
        do {
            // A file saved on Windows has CRLF line ends.
            root = try YamlLite.parse(text.replacingOccurrences(of: "\r\n", with: "\n"))
        } catch let e as YamlError {
            return (PolicySet(), [LogIssue(line: e.line, message: e.message)])
        } catch {
            return (PolicySet(), [LogIssue(line: 0, message: "\(error)")])
        }
        var reader = Reader(issues: [])
        let absenceTypes = root["absence_types"].map { reader.absenceTypes($0) } ?? []
        issues = reader.issues
        guard let list = root["policies"]?.items, !list.isEmpty else {
            issues.append(LogIssue(line: root.line, message: "no \"policies:\" list found; using the defaults"))
            return (PolicySet(absenceTypes: absenceTypes), issues)
        }
        var result: [Policy] = []
        for node in list {
            var p = Policy()
            var reader = Reader(issues: issues)
            reader.read(node, into: &p)
            issues = reader.issues
            result.append(p)
        }
        return (PolicySet(result, absenceTypes: absenceTypes), issues)
    }

    /// A commented template with the defaults, for the owner to edit on the PC.
    public static let template = """
    # Waybook company policy. Edit on the PC; the iPhone reads it from the backup folder
    # (Waybook/config/policy.yaml) when the app is opened. Durations: 8h, 30m, 1h30m.
    version: 1
    # Kinds of absence, in the order the iPhone offers them. The id stays fixed (days refer
    # to it); the name can change any time. A kind counts as the day's target unless it says
    # credits_target: false (e.g. a day off taken from overtime).
    absence_types:
      - { id: vacation, name: Urlaub }
      - { id: release, name: Freistellungstag }
      - { id: sick, name: Arbeitsunfähigkeit }
      # - { id: timeOff, name: Überstundenabbau, credits_target: false }
    policies:
      - valid_from: 2026-01-01
        week:
          target_hours: 35
          workdays: [mon, tue, wed, thu, fri]
        public_holidays: DE-NI          # DE-BY, DE-NW, … or DE for nationwide only
        window: { start: "06:00", end: "22:00" }   # time outside is never reported
        min_night_rest: 8h
        daily_cap:
          default: 10h
          trip_without_own_driving: 14h
        breaks:
          - { after: 6h, min: 30m }
          - { after: 9h, min: 45m }
        travel_time: full              # full | within_normal_hours | passive_factor
        normal_hours: { start: "07:00", end: "18:00" }   # for within_normal_hours
        passive_factor: 0.5            # for passive_factor
        rounding: { step: 15m, mode: nearest }           # nearest | up | down
        padding_break:
          placement: [before_return, longest_still, after_real_break]
          avoid: [calendar_meetings]   # [] lets padding breaks cover meetings
        separate_balance:
          draw_down: { prefer: home_office }             # home_office | any_workday | never
        balances_start: { date: 2026-11-30, overtime: 14h, separate: 0h }

    """
}

extension PolicySet {
    /// "8h", "30m", "1h30m", "7.5h", "7:30", "-2h"; a bare number means hours.
    public static func duration(_ text: String) -> TimeInterval? { Reader.parseDuration(text) }
}

private struct Reader {
    var issues: [LogIssue]

    /// `absence_types:` – a list of { id, name, credits_target }.
    mutating func absenceTypes(_ node: YNode) -> [AbsenceType] {
        guard case .list(let items, _) = node else {
            warn(node, "absence_types: expected a list like - { id: vacation, name: Urlaub }")
            return []
        }
        var out: [AbsenceType] = []
        for item in items {
            guard let id = item["id"]?.string, !id.isEmpty,
                  id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
                warn(item, "absence_types: every entry needs an id of letters, digits, - or _")
                continue
            }
            guard !out.contains(where: { $0.id == id }) else {
                warn(item, "absence_types: id \"\(id)\" appears twice")
                continue
            }
            var type = AbsenceType(id: id, name: AbsenceType.defaults.contains { $0.id == id } ? nil : id)
            if let name = item["name"]?.string, !name.isEmpty { type.name = name }
            if let credits = item["credits_target"] {
                switch credits.string?.lowercased() {
                case "true", "yes": type.creditsTarget = true
                case "false", "no": type.creditsTarget = false
                default: warn(credits, "credits_target: expected true or false")
                }
            } else if let builtIn = AbsenceType.defaults.first(where: { $0.id == id }) {
                type.creditsTarget = builtIn.creditsTarget
            }
            for entry in item.entries where !["id", "name", "credits_target"].contains(entry.key) {
                warn(entry.value, "unknown key absence_types.\(entry.key)")
            }
            out.append(type)
        }
        return out
    }

    mutating func warn(_ node: YNode, _ message: String) {
        issues.append(LogIssue(line: node.line, message: message))
    }

    mutating func read(_ node: YNode, into p: inout Policy) {
        for entry in node.entries {
            let v = entry.value
            switch entry.key {
            case "valid_from":
                if let d = v.string.flatMap(DayKey.init) { p.validFrom = d } else { warn(v, "valid_from: expected a date like 2026-01-01") }
            case "timezone":
                break // the phone's time zone is used; kept for documentation
            case "week":
                for e in v.entries {
                    switch e.key {
                    case "target_hours":
                        if let h = e.value.string.flatMap(Double.init) { p.weeklyTarget = h * 3600 } else { warn(e.value, "target_hours: expected a number") }
                    case "workdays":
                        let days = e.value.items.compactMap { $0.string.flatMap(Reader.weekday) }
                        if days.count == e.value.items.count, !days.isEmpty { p.workdays = Set(days) } else { warn(e.value, "workdays: expected [mon, tue, …]") }
                    default: warn(e.value, "unknown key week.\(e.key)")
                    }
                }
            case "public_holidays":
                if let s = v.string, s.hasPrefix("DE") { p.publicHolidays = s } else { warn(v, "public_holidays: expected DE or DE-XX") }
            case "window":
                if let w = clock(v) { p.windowStart = w.0; p.windowEnd = w.1 }
            case "normal_hours":
                if let w = clock(v) { p.normalHoursStart = w.0; p.normalHoursEnd = w.1 }
            case "min_night_rest":
                if let d = duration(v) { p.minNightRest = d }
            case "daily_cap":
                for e in v.entries {
                    switch e.key {
                    case "default": if let d = duration(e.value) { p.dailyCap = d }
                    case "trip_without_own_driving": if let d = duration(e.value) { p.tripCapWithoutDriving = d }
                    default: warn(e.value, "unknown key daily_cap.\(e.key)")
                    }
                }
            case "breaks":
                var list: [(TimeInterval, TimeInterval)] = []
                for item in v.items {
                    if let a = item["after"].flatMap({ duration($0) }), let m = item["min"].flatMap({ duration($0) }) {
                        list.append((a, m))
                    } else {
                        warn(item, "breaks: expected { after: 6h, min: 30m }")
                    }
                }
                if !list.isEmpty { p.breaks = list.sorted { $0.0 < $1.0 } }
            case "travel_time":
                switch v.string {
                case "full": p.travelTime = .full
                case "within_normal_hours": p.travelTime = .withinNormalHours
                case "passive_factor":
                    if case .passiveFactor = p.travelTime {} else { p.travelTime = .passiveFactor(0.5) }
                default: warn(v, "travel_time: expected full, within_normal_hours or passive_factor")
                }
            case "passive_factor":
                if let f = v.string.flatMap(Double.init), (0...1).contains(f) {
                    if case .passiveFactor = p.travelTime { p.travelTime = .passiveFactor(f) }
                    else if node["travel_time"]?.string == "passive_factor" { p.travelTime = .passiveFactor(f) }
                } else {
                    warn(v, "passive_factor: expected a number between 0 and 1")
                }
            case "rounding":
                if let step = v["step"] { if let d = duration(step), d > 0 { p.roundingStep = d } }
                if let mode = v["mode"] {
                    if let m = mode.string.flatMap(Policy.Rounding.init) { p.rounding = m } else { warn(mode, "rounding.mode: expected nearest, up or down") }
                }
            case "padding_break":
                if let placement = v["placement"] {
                    let list = placement.items.compactMap { $0.string.flatMap(Policy.Placement.init) }
                    if list.count == placement.items.count, !list.isEmpty { p.placement = list }
                    else { warn(placement, "placement: expected [before_return, longest_still, after_real_break]") }
                }
                if let avoid = v["avoid"] {
                    let names = avoid.items.compactMap(\.string)
                    if names.allSatisfy({ $0 == "calendar_meetings" }) { p.avoidMeetings = names.contains("calendar_meetings") }
                    else { warn(avoid, "avoid: expected [calendar_meetings] or []") }
                }
            case "separate_balance":
                if let prefer = v["draw_down"]?["prefer"] {
                    if let d = prefer.string.flatMap(Policy.DrawDownDays.init) { p.drawDown = d }
                    else { warn(prefer, "draw_down.prefer: expected home_office, any_workday or never") }
                }
            case "balances_start":
                if let d = v["date"]?.string.flatMap(DayKey.init) { p.balancesStart = d } else if v["date"] != nil { warn(v, "balances_start.date: expected a date") }
                if let o = v["overtime"] { if let d = duration(o, signed: true) { p.overtimeStart = d } }
                if let s = v["separate"] { if let d = duration(s, signed: true) { p.separateStart = d } }
            case "weekends_and_holidays", "avoid":
                break // decided per day in the app
            default:
                warn(v, "unknown key \(entry.key)")
            }
        }
    }

    static func weekday(_ s: String) -> Int? {
        ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7][s.lowercased().prefix(3).description]
    }

    mutating func clock(_ v: YNode) -> (Int, Int)? {
        guard let a = v["start"]?.string.flatMap(Reader.minutes), let b = v["end"]?.string.flatMap(Reader.minutes), b > a else {
            warn(v, "expected { start: \"06:00\", end: \"22:00\" }")
            return nil
        }
        return (a, b)
    }

    static func minutes(_ s: String) -> Int? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0...24).contains(p[0]), (0...59).contains(p[1]) else { return nil }
        return p[0] * 60 + p[1]
    }

    mutating func duration(_ v: YNode, signed: Bool = false) -> TimeInterval? {
        guard let s = v.string, let d = Reader.parseDuration(s), signed || d >= 0 else {
            warn(v, "expected a duration like 8h, 30m or 1h30m")
            return nil
        }
        return d
    }

    /// "8h", "30m", "1h30m", "7.5h", "7:30", "-2h".
    static func parseDuration(_ raw: String) -> TimeInterval? {
        var s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        var sign = 1.0
        if s.hasPrefix("-") { sign = -1; s.removeFirst() } else if s.hasPrefix("+") { s.removeFirst() }
        if s.contains(":") {
            let p = s.split(separator: ":").compactMap { Double($0) }
            return p.count == 2 ? sign * (p[0] * 3600 + p[1] * 60) : nil
        }
        var total = 0.0
        var number = ""
        var found = false
        for c in s {
            if c.isNumber || c == "." || c == "," {
                number.append(c == "," ? "." : c)
            } else if c == "h" || c == "m" {
                guard let n = Double(number) else { return nil }
                total += c == "h" ? n * 3600 : n * 60
                number = ""
                found = true
            } else if c != " " {
                return nil
            }
        }
        if !number.isEmpty {
            guard let n = Double(number), !found else { return nil }
            total += n * 3600 // a bare number means hours
        }
        return sign * total
    }
}
