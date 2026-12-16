import Foundation

public enum EmployerKind: String, Codable, Sendable {
    case work, travel, `break`
    /// Real work shown as a break to fit the cap or the minimum breaks.
    case policyBreak
    /// Travel that doesn't count (travel time rule).
    case uncountedTravel
    /// Hours taken out of the separate balance.
    case drawDown
    /// Real time outside the reporting window.
    case outsideWindow

    public var isActive: Bool { self == .work || self == .travel || self == .drawDown }
}

public struct EmployerSegment: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var kind: EmployerKind
    public var placeID: String?
    public var transport: TransportMode?
    public var drove: Bool?
    public var homeOffice: Bool

    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

public enum DayFlag: Equatable, Sendable {
    case weekendOrHoliday(String?)
    /// A weekend/holiday with work and no choice made yet (not reported until decided).
    case needsDecision
    case clipped(TimeInterval)
    case capped(TimeInterval)
    case breaksAdded
    case nightRest(TimeInterval)
    /// Trip day with a car leg nobody answered: counted as driving (10 h).
    case driverUnknown
    /// Absence type id.
    case absence(String)
    /// A past workday with neither work nor an absence.
    case unaccounted
}

/// One day of the employer version next to the real one.
public struct EmployerDay: Equatable, Sendable {
    public var day: DayKey
    public var real: Totals
    public var segments: [EmployerSegment] = []
    public var target: TimeInterval = 0
    /// Target hours credited by an absence (vacation, sick).
    public var credited: TimeInterval = 0
    public var cap: TimeInterval = 0
    public var flags: [DayFlag] = []
    public var holiday: String?
    /// Absence type id.
    public var absence: String?
    public var isWorkday = true
    public var isTripDay = false
    public var isHomeOffice = false
    /// Real active time minus reported time: what this day adds to the separate balance
    /// (negative when hours were taken out).
    public var toSeparate: TimeInterval = 0
    public var drawDownProposed: TimeInterval = 0
    /// Hours the user moved on this day from the overtime balance to registered overtime.
    public var registered: TimeInterval = 0

    public var reported: TimeInterval { segments.filter { $0.kind.isActive }.map(\.duration).reduce(0, +) }
    public var work: TimeInterval { segments.filter { $0.kind == .work || $0.kind == .drawDown }.map(\.duration).reduce(0, +) }
    public var travel: TimeInterval { segments.filter { $0.kind == .travel }.map(\.duration).reduce(0, +) }
    public var breaks: TimeInterval {
        guard let s = start, let e = end else { return 0 }
        return e.timeIntervalSince(s) - reported
    }
    public var policyBreak: TimeInterval { segments.filter { $0.kind == .policyBreak }.map(\.duration).reduce(0, +) }
    public var drawDown: TimeInterval { segments.filter { $0.kind == .drawDown }.map(\.duration).reduce(0, +) }
    public var start: Date? { segments.filter { $0.kind.isActive }.map(\.start).min() }
    public var end: Date? { segments.filter { $0.kind.isActive }.map(\.end).max() }
    /// What the day adds to the overtime balance, after what was moved to registered overtime.
    public var overtime: TimeInterval { reported + credited - target - registered }
    public var needsDecision: Bool { flags.contains(.needsDecision) }
    /// A draw-down proposal the user hasn't accepted or refused yet.
    public var drawDownOpen = false
}

public struct EmployerResult: Equatable, Sendable {
    public var days: [EmployerDay]
    /// Balances before the first day of `days` and after the last.
    public var overtimeBefore: TimeInterval
    public var separateBefore: TimeInterval
    public var overtimeAfter: TimeInterval
    public var separateAfter: TimeInterval
    /// Registered overtime ("Angemeldete Überstunden"): only what was moved there, from 0 at
    /// the balance start.
    public var registeredBefore: TimeInterval = 0
    public var registeredAfter: TimeInterval = 0
}

/// The employer version (SPEC 6.2): real segments fitted to the policy, plus both balances.
public struct EmployerEngine: Sendable {
    public var policies: PolicySet
    public var dayData: DayData
    public var calendar: WaybookCalendar
    public var holidays: HolidayCalendar
    /// Calendar meetings (iPhone or PC), which padding breaks wrap around.
    public var meetings: [DateInterval]

    public init(policies: PolicySet, dayData: DayData, calendar: WaybookCalendar, holidays: HolidayCalendar = HolidayCalendar(),
                meetings: [DateInterval] = []) {
        self.policies = policies
        self.dayData = dayData
        self.calendar = calendar
        self.holidays = holidays
        self.meetings = meetings.sorted { $0.start < $1.start }
    }

    /// Days from `first` to `last`. Balances run from the policy's balance start, so the
    /// days before `first` are computed too (their draw-downs depend on each other).
    public func compute(from first: DayKey, to last: DayKey, timeline: Timeline, now: Date) -> EmployerResult {
        let start = min(first, policies.balancesStart)
        var overtime: TimeInterval = 0
        var separate: TimeInterval = 0
        var registered: TimeInterval = 0
        var started = false
        var days: [EmployerDay] = []
        var overtimeBefore: TimeInterval = 0, separateBefore: TimeInterval = 0, registeredBefore: TimeInterval = 0
        var previousEnd: Date?
        let today = calendar.dayKey(now)
        var day = start
        while day <= last {
            let p = policies.policy(for: day)
            if !started && day >= policies.balancesStart {
                started = true
                overtime = p.overtimeStart
                separate = p.separateStart
            }
            if day == first {
                overtimeBefore = overtime
                separateBefore = separate
                registeredBefore = registered
            }
            let result = self.day(day, timeline: timeline, now: now, separateBefore: started ? separate : 0,
                                  previousEnd: previousEnd, isPast: day < today)
            if started {
                overtime += result.overtime
                separate += result.toSeparate
                registered += result.registered
            }
            previousEnd = result.end ?? previousEnd
            if day >= first { days.append(result) }
            day = calendar.adding(days: 1, to: day)
        }
        return EmployerResult(days: days, overtimeBefore: overtimeBefore, separateBefore: separateBefore,
                              overtimeAfter: overtime, separateAfter: separate,
                              registeredBefore: registeredBefore, registeredAfter: registered)
    }

    public func day(_ day: DayKey, timeline: Timeline, now: Date, separateBefore: TimeInterval,
                    previousEnd: Date?, isPast: Bool) -> EmployerDay {
        let p = policies.policy(for: day)
        let di = calendar.dayInterval(day)
        let holiday = holidays.name(of: day, region: p.publicHolidays)
        let isWorkday = p.workdays.contains(calendar.weekday(day)) && holiday == nil
        let decision = dayData.decision(day)

        // Real segments of the day, cut at midnight; private time doesn't count.
        let segs: [Segment] = timeline.segments(overlapping: di, now: now).compactMap { s in
            guard s.kind != .private else { return nil }
            var c = s
            c.start = max(s.start, di.start)
            c.end = min(s.end(or: now), di.end)
            return c.end! > c.start ? c : nil
        }
        var result = EmployerDay(day: day, real: timeline.totals(in: di, now: now))
        // Moved on any day, also one off or absent: it's a booking, not time worked.
        result.registered = decision.registeredOvertime ?? 0
        result.holiday = holiday
        result.isWorkday = isWorkday
        result.target = isWorkday ? p.dailyTarget : 0
        result.isTripDay = timeline.isTripDay(di, now: now)
        result.isHomeOffice = segs.contains { $0.isHomeOffice }
        let realActive = result.real.active

        if let absence = dayData.absence(day) {
            result.absence = absence
            result.credited = policies.absenceType(absence).creditsTarget ? result.target : 0
            result.flags.append(.absence(absence))
            result.toSeparate = realActive
            return result
        }
        if isWorkday && isPast && realActive == 0 { result.flags.append(.unaccounted) }

        if !isWorkday && realActive > 0 {
            result.flags.append(.weekendOrHoliday(holiday))
            let choice = decision.weekend ?? dayData.weekendDefault
            if choice == nil { result.flags.append(.needsDecision) }
            switch choice ?? .toSeparate {
            case .toSeparate:
                result.toSeparate = realActive
                return result
            case .leaveOut:
                return result
            case .reportAsIs:
                break
            }
        }

        // Clip to the reporting window; what lies outside stays visible as such.
        let midnight = calendar.date(day, hour: 0)
        let window = DateInterval(start: midnight.addingTimeInterval(TimeInterval(p.windowStart * 60)),
                                  end: midnight.addingTimeInterval(TimeInterval(p.windowEnd * 60)))
        var pieces: [EmployerSegment] = []
        var outside: [EmployerSegment] = []
        for s in segs {
            let kind: EmployerKind = s.kind == .work ? .work : (s.kind == .travel ? .travel : .break)
            let base = EmployerSegment(start: s.start, end: s.end!, kind: kind, placeID: s.placeID,
                                       transport: s.transport, drove: s.drove, homeOffice: s.isHomeOffice)
            for (from, to, inside) in [(base.start, min(base.end, window.start), false),
                                       (max(base.start, window.start), min(base.end, window.end), true),
                                       (max(base.start, window.end), base.end, false)] where to > from {
                var c = base
                c.start = from
                c.end = to
                if inside {
                    pieces.append(c)
                } else if kind != .break {
                    c.kind = .outsideWindow
                    outside.append(c)
                }
            }
        }
        pieces.sort { $0.start < $1.start }
        let clipped = outside.map(\.duration).reduce(0, +)
        if clipped >= 60 { result.flags.append(.clipped(clipped)) }

        pieces = applyTravelRule(pieces, policy: p, day: day)
        // Rounding comes before the cap, so the padding break absorbs the residue and the day
        // reports exactly the cap (SPEC 6.2 example: 10:00 h, not 9:56 h).
        pieces = roundEdges(pieces, step: p.roundingStep, mode: p.rounding)

        // Cap and minimum breaks: the excess becomes a policy break.
        let cars = segs.filter { $0.kind == .travel && $0.transport == .car }
        if result.isTripDay && cars.contains(where: { $0.drove == nil }) { result.flags.append(.driverUnknown) }
        // Unanswered car legs count as driving: the lower cap is the safe side.
        let ownDriving = cars.contains { $0.drove != false }
        result.cap = result.isTripDay && !ownDriving ? p.tripCapWithoutDriving : p.dailyCap
        let active = Self.active(pieces)
        if active > 0 {
            let breaksInSpan = Self.countedBreaks(pieces)
            let t = Self.reportable(active: active, breaks: breaksInSpan, cap: result.cap, policy: p)
            let padding = active - t
            if padding >= 60 {
                if active > result.cap { result.flags.append(.capped(result.cap)) }
                if t < min(active, result.cap) { result.flags.append(.breaksAdded) }
                pieces = place(padding, in: pieces, policy: p, decision: decision, isTripDay: result.isTripDay)
            }
        }

        // Draw-down (A3): proposed on eligible past days, applied once accepted.
        let reportedSoFar = Self.active(pieces)
        let eligible = p.drawDown == .anyWorkday || (p.drawDown == .homeOffice && result.isHomeOffice)
        if isWorkday, isPast, eligible, reportedSoFar > 0, reportedSoFar < result.target {
            var amount = min(separateBefore, result.target - reportedSoFar, result.cap - reportedSoFar)
            if p.roundingStep > 0 { amount = (amount / p.roundingStep).rounded(.down) * p.roundingStep }
            if amount >= 60 {
                result.drawDownProposed = amount
                switch decision.drawDown {
                case true?: pieces = extend(pieces, by: amount, window: window, policy: p)
                case false?: break
                case nil: result.drawDownOpen = true
                }
            }
        }

        result.segments = (pieces + outside).sorted { $0.start < $1.start }
        // Night rest is only checked, never shifted.
        if let previousEnd, let start = result.start, start.timeIntervalSince(previousEnd) < p.minNightRest {
            result.flags.append(.nightRest(start.timeIntervalSince(previousEnd)))
        }
        result.toSeparate = realActive - result.reported
        return result
    }

    /// Gaps between reported stretches; only breaks of 15 min or more count (ArbZG § 4).
    static func countedBreaks(_ pieces: [EmployerSegment]) -> TimeInterval {
        var runs: [(Date, Date)] = []
        for s in pieces.filter({ $0.kind.isActive }).sorted(by: { $0.start < $1.start }) {
            if let last = runs.last, s.start <= last.1 {
                runs[runs.count - 1].1 = max(last.1, s.end)
            } else {
                runs.append((s.start, s.end))
            }
        }
        return zip(runs, runs.dropFirst()).map { $1.0.timeIntervalSince($0.1) }.filter { $0 >= 15 * 60 }.reduce(0, +)
    }

    static func active(_ pieces: [EmployerSegment]) -> TimeInterval {
        pieces.filter { $0.kind.isActive }.map(\.duration).reduce(0, +)
    }

    /// The most active time that fits the cap with the minimum breaks, when everything not
    /// reported becomes a break: max t ≤ min(active, cap) with breaks + active − t ≥ required(t).
    static func reportable(active: TimeInterval, breaks: TimeInterval, cap: TimeInterval, policy p: Policy) -> TimeInterval {
        let limit = min(active, cap)
        var candidates = [limit] + p.breaks.map(\.after)
        candidates += ([0] + p.breaks.map(\.min)).map { breaks + active - $0 }
        return candidates
            .filter { $0 >= 0 && $0 <= limit && breaks + active - $0 >= p.requiredBreak(forActive: $0) }
            .max() ?? 0
    }

    // MARK: steps

    private func applyTravelRule(_ pieces: [EmployerSegment], policy p: Policy, day: DayKey) -> [EmployerSegment] {
        switch p.travelTime {
        case .full:
            return pieces
        case .passiveFactor(let f):
            return pieces.flatMap { s -> [EmployerSegment] in
                // Only passenger time is discounted; driving is work.
                guard s.kind == .travel, s.transport != .car || s.drove == false else { return [s] }
                let counted = s.duration * f
                var a = s, b = s
                a.end = s.start.addingTimeInterval(counted)
                b.start = a.end
                b.kind = .uncountedTravel
                return [a, b].filter { $0.duration > 0 }
            }
        case .withinNormalHours:
            let base = calendar.date(day, hour: 0)
            let normal = DateInterval(start: base.addingTimeInterval(TimeInterval(p.normalHoursStart * 60)),
                                      end: base.addingTimeInterval(TimeInterval(p.normalHoursEnd * 60)))
            return pieces.flatMap { s -> [EmployerSegment] in
                guard s.kind == .travel else { return [s] }
                var out: [EmployerSegment] = []
                for (from, to, inside) in [(s.start, min(s.end, normal.start), false),
                                           (max(s.start, normal.start), min(s.end, normal.end), true),
                                           (max(s.start, normal.end), s.end, false)] where to > from {
                    var c = s
                    c.start = from
                    c.end = to
                    if !inside { c.kind = .uncountedTravel }
                    out.append(c)
                }
                return out
            }
        }
    }

    /// Turns `amount` of active time into a policy break, by the placement rules in order
    /// (a break the user moved comes first). The break always stays inside the day: at the
    /// day's start or end it would only shorten the day and not count as a break.
    private func place(_ amount: TimeInterval, in pieces: [EmployerSegment], policy p: Policy,
                       decision: DayDecision, isTripDay: Bool) -> [EmployerSegment] {
        let active = pieces.filter { $0.kind.isActive }
        guard let first = active.map(\.start).min(), let last = active.map(\.end).max() else { return pieces }
        let edge = max(p.roundingStep, 60)
        let bounds = DateInterval(start: first.addingTimeInterval(edge), end: max(first.addingTimeInterval(edge), last.addingTimeInterval(-edge)))
        func snap(_ d: Date) -> Date {
            p.roundingStep > 0 ? Date(timeIntervalSince1970: (d.timeIntervalSince1970 / p.roundingStep).rounded() * p.roundingStep) : d
        }
        var pieces = pieces
        var left = amount
        // Where the user put the break, it stays, meeting or not.
        if let start = decision.paddingStart {
            left = carve(&pieces, left, anchor: start, backward: false, bounds: bounds, avoid: [])
        }
        let avoid = p.avoidMeetings ? meetings.filter { $0.end > bounds.start && $0.start < bounds.end } : []
        for rule in p.placement where left >= 60 {
            switch rule {
            case .beforeReturn:
                guard isTripDay, let ret = pieces.last(where: { $0.kind == .travel || $0.kind == .uncountedTravel }),
                      pieces.contains(where: { $0.kind == .work && $0.end <= ret.start }) else { continue }
                left = carve(&pieces, left, anchor: ret.start, backward: true, bounds: bounds, avoid: avoid)
            case .longestStill:
                // In the middle of the longest stretch of work, like a lunch break.
                guard let longest = pieces.filter({ $0.kind == .work }).max(by: { $0.duration < $1.duration }) else { continue }
                let mid = longest.start.addingTimeInterval(longest.duration / 2)
                let start = max(longest.start, snap(mid.addingTimeInterval(-left / 2)))
                left = carve(&pieces, left, anchor: start, backward: false, bounds: bounds, avoid: avoid)
            case .afterRealBreak:
                guard let br = pieces.filter({ $0.kind == .break }).max(by: { $0.duration < $1.duration }) else { continue }
                left = carve(&pieces, left, anchor: br.end, backward: false, bounds: bounds, avoid: avoid)
            }
        }
        // Whatever is left: from the end of the day backwards, over meetings only if nothing
        // else is free.
        if left >= 60 {
            left = carve(&pieces, left, anchor: bounds.end, backward: true, bounds: bounds, avoid: avoid)
        }
        if left >= 60 {
            left = carve(&pieces, left, anchor: bounds.end, backward: true, bounds: bounds, avoid: [])
        }
        return pieces
    }

    /// Converts active time next to `anchor` (going backward or forward, over breaks) into a
    /// policy break, never outside `bounds` and never inside `avoid` (meetings). Returns what
    /// couldn't be placed. A piece of free time squeezed against a meeting is skipped when it
    /// is shorter than 15 minutes: as a break it wouldn't count (ArbZG § 4).
    private func carve(_ pieces: inout [EmployerSegment], _ amount: TimeInterval, anchor: Date, backward: Bool,
                       bounds: DateInterval, avoid: [DateInterval]) -> TimeInterval {
        var left = amount
        var replaced: [Int: [EmployerSegment]] = [:]
        let order = backward ? Array(pieces.indices.reversed()) : Array(pieces.indices)
        for idx in order where left > 0 {
            let s = pieces[idx]
            guard s.kind == .work || s.kind == .travel else { continue }
            let lo = backward ? max(s.start, bounds.start) : max(s.start, anchor, bounds.start)
            let hi = backward ? min(s.end, anchor, bounds.end) : min(s.end, bounds.end)
            guard hi > lo else { continue }
            var free = Self.subtract(avoid, from: lo, to: hi)
            if backward { free.reverse() }
            var cuts: [(Date, Date)] = []
            for f in free where left > 0 {
                let length = f.end.timeIntervalSince(f.start)
                let squeezed = avoid.contains { $0.start == f.end || $0.end == f.start }
                if squeezed && length < min(left, 15 * 60) { continue }
                let take = min(left, length)
                cuts.append(backward ? (f.end.addingTimeInterval(-take), f.end) : (f.start, f.start.addingTimeInterval(take)))
                left -= take
            }
            if !cuts.isEmpty { replaced[idx] = split(s, cuts: cuts.sorted { $0.0 < $1.0 }) }
        }
        pieces = pieces.enumerated().flatMap { replaced[$0.offset] ?? [$0.element] }
        return left
    }

    /// `from`…`to` without the intervals in `avoid`, in time order.
    static func subtract(_ avoid: [DateInterval], from: Date, to: Date) -> [DateInterval] {
        var out: [DateInterval] = []
        var cursor = from
        for m in avoid.sorted(by: { $0.start < $1.start }) where m.end > cursor && m.start < to {
            if m.start > cursor { out.append(DateInterval(start: cursor, end: m.start)) }
            cursor = max(cursor, m.end)
        }
        if cursor < to { out.append(DateInterval(start: cursor, end: to)) }
        return out
    }

    private func split(_ s: EmployerSegment, cuts: [(Date, Date)]) -> [EmployerSegment] {
        var parts: [EmployerSegment] = []
        var cursor = s.start
        for (from, to) in cuts {
            if from > cursor { var a = s; a.start = cursor; a.end = from; parts.append(a) }
            var mid = s
            mid.start = from
            mid.end = to
            mid.kind = .policyBreak
            parts.append(mid)
            cursor = to
        }
        if cursor < s.end { var b = s; b.start = cursor; parts.append(b) }
        return parts
    }

    /// Draw-down: more work after the day's end (within the window), else before its start.
    /// If the longer day needs a longer break, the break goes between the real time and the
    /// added time.
    private func extend(_ pieces: [EmployerSegment], by amount: TimeInterval, window: DateInterval,
                        policy p: Policy) -> [EmployerSegment] {
        let active = pieces.filter { $0.kind.isActive }
        guard let first = active.min(by: { $0.start < $1.start }),
              let last = active.max(by: { $0.end < $1.end }) else { return pieces }
        var gap = max(0, p.requiredBreak(forActive: Self.active(pieces) + amount) - Self.countedBreaks(pieces))
        if gap > 0 { gap = max(gap, 15 * 60) }
        if gap > 0, p.roundingStep > 0 { gap = (gap / p.roundingStep).rounded(.up) * p.roundingStep }
        func piece(_ from: Date, _ to: Date, _ kind: EmployerKind, like s: EmployerSegment) -> EmployerSegment {
            EmployerSegment(start: from, end: to, kind: kind, placeID: s.placeID, transport: nil, drove: nil,
                            homeOffice: s.homeOffice)
        }
        var out = pieces
        let after = min(amount, max(0, window.end.timeIntervalSince(last.end) - gap))
        if after > 0 {
            let start = last.end.addingTimeInterval(gap)
            if gap > 0 { out.append(piece(last.end, start, .break, like: last)) }
            out.append(piece(start, start.addingTimeInterval(after), .drawDown, like: last))
        }
        let beforeGap = after > 0 ? 0 : gap
        let before = min(amount - after, max(0, first.start.timeIntervalSince(window.start) - beforeGap))
        if before > 0 {
            let end = first.start.addingTimeInterval(-beforeGap)
            out.append(piece(end.addingTimeInterval(-before), end, .drawDown, like: first))
            if beforeGap > 0 { out.append(piece(end, first.start, .break, like: first)) }
        }
        return out.sorted { $0.start < $1.start }
    }

    /// Rounds the edges between reported and unreported time (start and end of the day, real
    /// breaks); a change from work to travel inside a stretch keeps its minute. `up` rounds in
    /// the employee's favour (start earlier, end later), `down` the other way.
    private func roundEdges(_ pieces: [EmployerSegment], step: TimeInterval, mode: Policy.Rounding) -> [EmployerSegment] {
        guard step > 0 else { return pieces }
        func r(_ d: Date, _ rule: FloatingPointRoundingRule) -> Date {
            Date(timeIntervalSince1970: (d.timeIntervalSince1970 / step).rounded(rule) * step)
        }
        let startRule: FloatingPointRoundingRule = mode == .nearest ? .toNearestOrAwayFromZero : (mode == .up ? .down : .up)
        let endRule: FloatingPointRoundingRule = mode == .nearest ? .toNearestOrAwayFromZero : (mode == .up ? .up : .down)
        // Edges: where a run of adjacent reported pieces starts or ends.
        var edges: [Date: Date] = [:]
        let active = pieces.filter { $0.kind.isActive }.sorted { $0.start < $1.start }
        var runStart: Date?
        var runEnd: Date?
        for s in active {
            if let e = runEnd, s.start <= e {
                runEnd = max(e, s.end)
                continue
            }
            if let a = runStart, let e = runEnd {
                edges[a] = r(a, startRule)
                edges[e] = r(e, endRule)
            }
            runStart = s.start
            runEnd = s.end
        }
        if let a = runStart, let e = runEnd {
            edges[a] = r(a, startRule)
            edges[e] = r(e, endRule)
        }
        return pieces.compactMap { s in
            var c = s
            c.start = edges[s.start] ?? s.start
            c.end = edges[s.end] ?? s.end
            return c.end > c.start ? c : nil
        }
    }
}
