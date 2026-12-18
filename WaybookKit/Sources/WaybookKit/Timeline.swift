import Foundation

/// The user's corrections, stored separately from the raw events.
///
/// `segments` holds confirmed or edited copies of derived segments (same id) and segments
/// the user created (ids starting with "u"). They win over anything derived: derived
/// segments are cut around them.
public struct Overrides: Codable, Equatable, Sendable {
    public var segments: [String: Segment]
    /// Ids of derived segments the user removed.
    public var deleted: Set<String>
    public var trips: [String: Trip]
    public var deletedTrips: Set<String>

    public init(segments: [String: Segment] = [:], deleted: Set<String> = [],
                trips: [String: Trip] = [:], deletedTrips: Set<String> = []) {
        self.segments = segments
        self.deleted = deleted
        self.trips = trips
        self.deletedTrips = deletedTrips
    }

    /// Stop or Pause by the user: ends every override still open at `date`, so the button
    /// always ends what the user sees, even where no derived segment carries its end.
    /// Returns whether anything changed.
    @discardableResult
    public mutating func endRunning(at date: Date) -> Bool {
        var changed = false
        for (id, seg) in segments where seg.end == nil && seg.start < date {
            segments[id]?.end = date
            changed = true
        }
        return changed
    }
}

/// The final timeline: derived segments with the user's corrections applied.
public struct Timeline: Equatable, Sendable {
    public var segments: [Segment]
    public var trips: [Trip]

    public init(segments: [Segment], trips: [Trip]) {
        self.segments = segments
        self.trips = trips
    }

    public init(derived: DerivedTimeline, overrides: Overrides) {
        let byID = Dictionary(derived.segments.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let user = overrides.segments.values.filter { !overrides.deleted.contains($0.id) }.compactMap { seg -> Segment? in
            // A piece copied while its segment still ran (an earlier piece was edited, see
            // `materializeIfPiece`) ends where that segment ends: leaving the place, Pause or
            // Stop close the segment, and the copy with it. Without this it ran forever
            // and hid everything after it (2026-12-17).
            guard seg.end == nil, let base = seg.id.split(separator: ".").first,
                  base.count < seg.id.count, let end = byID[String(base)]?.end else { return seg }
            guard end > seg.start else { return nil }
            var closed = seg
            closed.end = end
            return closed
        }
        // A break or private time the user added cuts their own work and travel too, e.g. a
        // lunch break inside a work entry they had already confirmed; otherwise both would
        // count and the time twice.
        let pauses = user.filter { !$0.kind.isActive }
        let pauseCuts = pauses.map { ($0.start, $0.end ?? .distantFuture) }
        var result = pauses
        for seg in user where seg.kind.isActive {
            result.append(contentsOf: Timeline.subtract(seg, cuts: pauseCuts))
        }
        let cuts = user.map { ($0.start, $0.end ?? .distantFuture) }
        for seg in derived.segments where overrides.segments[seg.id] == nil && !overrides.deleted.contains(seg.id) {
            result.append(contentsOf: Timeline.subtract(seg, cuts: cuts))
        }
        result.sort { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }

        var trips = derived.trips.filter { overrides.trips[$0.id] == nil && !overrides.deletedTrips.contains($0.id) }
        trips += overrides.trips.values.filter { !overrides.deletedTrips.contains($0.id) }
        trips.sort { $0.start < $1.start }
        self.init(segments: result, trips: trips)
    }

    /// The parts of `seg` not covered by any cut. The first part keeps the id; further
    /// parts get ".1", ".2", … so they stay addressable.
    static func subtract(_ seg: Segment, cuts: [(Date, Date)]) -> [Segment] {
        var pieces: [(Date, Date)] = [(seg.start, seg.end ?? .distantFuture)]
        for (cs, ce) in cuts where ce > cs {
            pieces = pieces.flatMap { (s, e) -> [(Date, Date)] in
                if ce <= s || cs >= e { return [(s, e)] }
                var out: [(Date, Date)] = []
                if cs > s { out.append((s, cs)) }
                if ce < e { out.append((ce, e)) }
                return out
            }
        }
        return pieces.enumerated().map { index, piece in
            var s = seg
            s.id = index == 0 ? seg.id : "\(seg.id).\(index)"
            s.start = piece.0
            s.end = piece.1 == .distantFuture ? nil : piece.1
            return s
        }
    }

    public var running: Segment? { segments.last(where: { $0.isRunning }) }

    public var runningTrip: Trip? { trips.last(where: { $0.end == nil }) }

    /// Segments overlapping `interval`, unclipped.
    public func segments(overlapping interval: DateInterval, now: Date) -> [Segment] {
        segments.filter { $0.start < interval.end && $0.end(or: now) > interval.start }
    }

    public func totals(in interval: DateInterval, now: Date) -> Totals {
        var t = Totals()
        for seg in segments(overlapping: interval, now: now) {
            let d = seg.overlap(with: interval, now: now)
            switch seg.kind {
            case .work: t.work += d
            case .travel: t.travel += d
            case .break: t.breaks += d
            case .private: break
            }
        }
        return t
    }

    /// Finished segments in `interval` that are still only detected.
    public func openItems(in interval: DateInterval, now: Date) -> [Segment] {
        segments(overlapping: interval, now: now).filter { $0.state == .detected && !$0.isRunning }
    }

    public func isTripDay(_ interval: DateInterval, now: Date) -> Bool {
        trips.contains { $0.start < interval.end && ($0.end ?? now) > interval.start }
    }

    public func isHomeOfficeDay(_ interval: DateInterval, now: Date) -> Bool {
        segments(overlapping: interval, now: now).contains { $0.isHomeOffice }
    }
}

public struct Totals: Equatable, Sendable {
    public var work: TimeInterval = 0
    public var travel: TimeInterval = 0
    public var breaks: TimeInterval = 0

    public init(work: TimeInterval = 0, travel: TimeInterval = 0, breaks: TimeInterval = 0) {
        self.work = work
        self.travel = travel
        self.breaks = breaks
    }

    /// Working time: work plus travel.
    public var active: TimeInterval { work + travel }
}

// MARK: - Weekly review

public struct DaySummary: Equatable, Sendable, Identifiable {
    public var day: DayKey
    public var totals: Totals
    public var openItems: Int
    public var isHomeOffice: Bool
    public var isTrip: Bool
    public var isWeekend: Bool

    public var id: DayKey { day }
}

public struct WeekSummary: Equatable, Sendable {
    public var interval: DateInterval
    public var week: Int
    public var days: [DaySummary]

    public var totals: Totals {
        days.reduce(into: Totals()) { acc, d in
            acc.work += d.totals.work
            acc.travel += d.totals.travel
            acc.breaks += d.totals.breaks
        }
    }

    public var openItems: Int { days.reduce(0) { $0 + $1.openItems } }
}

extension Timeline {
    /// One row per day; weekend days only when something happened on them.
    public func weekSummary(containing date: Date, calendar: WaybookCalendar, now: Date) -> WeekSummary {
        let interval = calendar.weekInterval(containing: date)
        var days: [DaySummary] = []
        for day in calendar.days(in: interval) {
            let di = calendar.dayInterval(day)
            let summary = DaySummary(day: day, totals: totals(in: di, now: now),
                                     openItems: openItems(in: di, now: now).count,
                                     isHomeOffice: isHomeOfficeDay(di, now: now),
                                     isTrip: isTripDay(di, now: now),
                                     isWeekend: calendar.isWeekend(day))
            if !summary.isWeekend || summary.totals.active > 0 || summary.totals.breaks > 0 {
                days.append(summary)
            }
        }
        return WeekSummary(interval: interval, week: calendar.isoWeek(interval.start).week, days: days)
    }
}
