import Foundation

/// A stretch of time far from home (SPEC 9.2). On days off the phone records the route
/// while you are away, so any trip can still become a holiday afterwards.
public struct AwayPeriod: Hashable, Sendable, Identifiable {
    public var start: Date
    /// nil while you are still away.
    public var end: Date?
    /// The position farthest from home, which names the trip.
    public var farLat: Double
    public var farLon: Double
    public var farDistance: Double

    public init(start: Date, end: Date?, farLat: Double, farLon: Double, farDistance: Double) {
        self.start = start
        self.end = end
        self.farLat = farLat
        self.farLon = farLon
        self.farDistance = farDistance
    }

    public var id: Date { start }

    public func interval(now: Date) -> DateInterval {
        DateInterval(start: start, end: max(start, end ?? now))
    }
}

public enum AwayDetector {
    /// nil without a home place.
    public static func isAway(lat: Double, lon: Double, home: Place?, radius: Double) -> Bool? {
        guard let home else { return nil }
        return Geo.distance(lat, lon, home.latitude, home.longitude) > radius
    }

    /// Positions this close in time to leaving or coming back are taken as its moment.
    static let link: TimeInterval = 2 * 3600

    /// Periods away from home in the track and the visits. One runs from the last position
    /// at home before leaving (when it is near enough in time) to the first one back; a gap
    /// without positions doesn't end it. Shorter ones than `minDuration` are left out.
    public static func periods(points: [TrackPoint], visits: [Visit], home: Place, radius: Double,
                               minDuration: TimeInterval = 4 * 3600, now: Date) -> [AwayPeriod] {
        struct Fix {
            var t: Date
            var lat: Double
            var lon: Double
        }
        var fixes = points.map { Fix(t: $0.t, lat: $0.lat, lon: $0.lon) }
        for v in visits where v.arrival > .distantPast {
            fixes.append(Fix(t: v.arrival, lat: v.lat, lon: v.lon))
            if let d = v.departure, d < .distantFuture { fixes.append(Fix(t: d, lat: v.lat, lon: v.lon)) }
        }
        fixes.sort { $0.t < $1.t }

        var result: [AwayPeriod] = []
        var lastHome: Date?
        var open: (period: AwayPeriod, lastOut: Date)?
        for f in fixes {
            let d = Geo.distance(f.lat, f.lon, home.latitude, home.longitude)
            if d > radius {
                if var o = open {
                    o.lastOut = f.t
                    if d > o.period.farDistance {
                        o.period.farLat = f.lat
                        o.period.farLon = f.lon
                        o.period.farDistance = d
                    }
                    open = o
                } else {
                    let start = lastHome.map { f.t.timeIntervalSince($0) <= link ? $0 : f.t } ?? f.t
                    open = (AwayPeriod(start: start, end: nil, farLat: f.lat, farLon: f.lon, farDistance: d), f.t)
                }
            } else {
                if var o = open {
                    o.period.end = f.t.timeIntervalSince(o.lastOut) <= link ? f.t : o.lastOut
                    if o.period.end!.timeIntervalSince(o.period.start) >= minDuration { result.append(o.period) }
                    open = nil
                }
                lastHome = f.t
            }
        }
        if let o = open, now.timeIntervalSince(o.period.start) >= minDuration {
            result.append(o.period)
        }
        return result
    }

    /// The periods worth offering as a holiday: mostly on days off, not covered by a holiday
    /// or a business trip the user kept, not dismissed.
    public static func suggestions(_ periods: [AwayPeriod], calendar: WaybookCalendar, now: Date,
                                   isDayOff: (DayKey) -> Bool, vacations: [Vacation], trips: [Trip],
                                   dismissed: [Date]) -> [AwayPeriod] {
        periods.filter { p in
            let interval = p.interval(now: now)
            guard !vacations.overlaps(interval) else { return false }
            guard !dismissed.contains(where: { abs($0.timeIntervalSince(p.start)) < 3600 }) else { return false }
            let keptTrip = trips.contains { t in
                t.state != .detected && t.start < interval.end && (t.end ?? now) > interval.start
            }
            guard !keptTrip else { return false }
            let days = calendar.days(in: interval)
            return !days.isEmpty && days.filter(isDayOff).count * 2 >= days.count
        }
    }
}

/// Absences shown as ranges: one kind on workdays in a row, weekends and public holidays in
/// between don't break it.
public struct AbsenceRange: Hashable, Sendable, Identifiable {
    public var typeID: String
    /// The days that carry the absence.
    public var days: [DayKey]

    public init(typeID: String, days: [DayKey]) {
        self.typeID = typeID
        self.days = days
    }

    public var first: DayKey { days[0] }
    public var last: DayKey { days[days.count - 1] }
    public var id: String { "\(typeID)|\(first)" }
}

extension DayData {
    /// The absences from `from` on, as ranges in date order.
    public func absenceRanges(from: DayKey, calendar: WaybookCalendar, isWorkday: (DayKey) -> Bool) -> [AbsenceRange] {
        let marked = absences.compactMap { key, type -> (DayKey, String)? in
            guard let day = DayKey(key), day >= from else { return nil }
            return (day, type)
        }.sorted { $0.0 < $1.0 }
        var result: [AbsenceRange] = []
        for (day, type) in marked {
            if var last = result.last, last.typeID == type, onlyFreeDaysBetween(last.last, day, calendar: calendar, isWorkday: isWorkday) {
                last.days.append(day)
                result[result.count - 1] = last
            } else {
                result.append(AbsenceRange(typeID: type, days: [day]))
            }
        }
        return result
    }

    private func onlyFreeDaysBetween(_ a: DayKey, _ b: DayKey, calendar: WaybookCalendar, isWorkday: (DayKey) -> Bool) -> Bool {
        var day = calendar.adding(days: 1, to: a)
        var steps = 0
        while day < b {
            if isWorkday(day) || absence(day) != nil { return false }
            day = calendar.adding(days: 1, to: day)
            steps += 1
            if steps > 14 { return false }
        }
        return true
    }
}
