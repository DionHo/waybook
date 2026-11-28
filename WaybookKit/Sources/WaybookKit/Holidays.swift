import Foundation

/// German public holidays, computed offline. Region codes as in ISO 3166-2 ("DE-NI");
/// "DE" means the nationwide ones only. Regional rules as of 2025.
public enum GermanHolidays {
    public static func holidays(year: Int, region: String) -> [DayKey: String] {
        let state = region.count == 5 ? String(region.suffix(2)) : ""
        let easter = easterSunday(year)
        func fixed(_ m: Int, _ d: Int) -> DayKey { DayKey(year: year, month: m, day: d) }
        func fromEaster(_ offset: Int) -> DayKey { add(offset, to: easter) }

        var h: [DayKey: String] = [
            fixed(1, 1): "Neujahr",
            fromEaster(-2): "Karfreitag",
            fromEaster(1): "Ostermontag",
            fixed(5, 1): "Tag der Arbeit",
            fromEaster(39): "Christi Himmelfahrt",
            fromEaster(50): "Pfingstmontag",
            fixed(10, 3): "Tag der Deutschen Einheit",
            fixed(12, 25): "1. Weihnachtstag",
            fixed(12, 26): "2. Weihnachtstag",
        ]
        if ["BW", "BY", "ST"].contains(state) { h[fixed(1, 6)] = "Heilige Drei Könige" }
        if state == "BE" || (state == "MV" && year >= 2023) { h[fixed(3, 8)] = "Internationaler Frauentag" }
        if ["BW", "BY", "HE", "NW", "RP", "SL"].contains(state) { h[fromEaster(60)] = "Fronleichnam" }
        if state == "SL" { h[fixed(8, 15)] = "Mariä Himmelfahrt" }
        if state == "TH" && year >= 2019 { h[fixed(9, 20)] = "Weltkindertag" }
        if ["BB", "MV", "SN", "ST", "TH"].contains(state)
            || (["HB", "HH", "NI", "SH"].contains(state) && year >= 2018) || year == 2017 {
            h[fixed(10, 31)] = "Reformationstag"
        }
        if ["BW", "BY", "NW", "RP", "SL"].contains(state) { h[fixed(11, 1)] = "Allerheiligen" }
        if state == "SN" {
            // Wednesday before 23 November.
            var d = fixed(11, 22)
            while weekday(d) != 4 { d = add(-1, to: d) }
            h[d] = "Buß- und Bettag"
        }
        return h
    }

    /// Anonymous Gregorian algorithm (Meeus/Jones/Butcher).
    public static func easterSunday(_ y: Int) -> DayKey {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4
        let f = (b + 8) / 25, g = (b - f + 1) / 3, h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return DayKey(year: y, month: month, day: day)
    }

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func add(_ days: Int, to key: DayKey) -> DayKey {
        let date = utc.date(from: DateComponents(year: key.year, month: key.month, day: key.day, hour: 12))!
        let c = utc.dateComponents([.year, .month, .day], from: utc.date(byAdding: .day, value: days, to: date)!)
        return DayKey(year: c.year!, month: c.month!, day: c.day!)
    }

    static func weekday(_ key: DayKey) -> Int {
        utc.component(.weekday, from: utc.date(from: DateComponents(year: key.year, month: key.month, day: key.day, hour: 12))!)
    }
}

/// Holiday lookups with a per-year cache.
public final class HolidayCalendar: @unchecked Sendable {
    private var cache: [String: [DayKey: String]] = [:]
    private let lock = NSLock()

    public init() {}

    public func name(of day: DayKey, region: String) -> String? {
        let key = "\(region)-\(day.year)"
        return lock.locked {
            if cache[key] == nil { cache[key] = GermanHolidays.holidays(year: day.year, region: region) }
            return cache[key]![day]
        }
    }
}
