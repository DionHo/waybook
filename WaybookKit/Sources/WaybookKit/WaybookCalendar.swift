import Foundation

/// A calendar day independent of time zone, e.g. "2026-11-17".
public struct DayKey: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(_ string: String) {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func < (a: DayKey, b: DayKey) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}

/// Calendar arithmetic in the user's time zone. Weeks start on Monday (ISO 8601).
public struct WaybookCalendar: Sendable {
    public let calendar: Calendar

    public init(timeZone: TimeZone = .current) {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        calendar = c
    }

    public var timeZone: TimeZone { calendar.timeZone }

    public func dayKey(_ date: Date) -> DayKey {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return DayKey(year: c.year!, month: c.month!, day: c.day!)
    }

    public func startOfDay(_ day: DayKey) -> Date {
        calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))!
    }

    public func dayInterval(_ day: DayKey) -> DateInterval {
        let start = startOfDay(day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        return DateInterval(start: start, end: end)
    }

    public func dayInterval(containing date: Date) -> DateInterval {
        dayInterval(dayKey(date))
    }

    public func weekInterval(containing date: Date) -> DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: date)!
    }

    public func monthInterval(containing date: Date) -> DateInterval {
        calendar.dateInterval(of: .month, for: date)!
    }

    /// The given wall-clock time on `day`.
    public func date(_ day: DayKey, hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                           hour: hour, minute: minute))!
    }

    public func adding(days: Int, to day: DayKey) -> DayKey {
        dayKey(calendar.date(byAdding: .day, value: days, to: date(day, hour: 12))!)
    }

    /// Every day that overlaps `interval`.
    public func days(in interval: DateInterval) -> [DayKey] {
        var result: [DayKey] = []
        var day = dayKey(interval.start)
        while startOfDay(day) < interval.end {
            result.append(day)
            day = adding(days: 1, to: day)
        }
        return result
    }

    public func isoWeek(_ date: Date) -> (year: Int, week: Int) {
        let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return (c.yearForWeekOfYear!, c.weekOfYear!)
    }

    public func weekday(_ day: DayKey) -> Int {
        calendar.component(.weekday, from: date(day, hour: 12))
    }

    /// Saturday or Sunday.
    public func isWeekend(_ day: DayKey) -> Bool {
        let w = weekday(day)
        return w == 1 || w == 7
    }

    public func minutesSinceMidnight(_ date: Date) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return c.hour! * 60 + c.minute!
    }
}
