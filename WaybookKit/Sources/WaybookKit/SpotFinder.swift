import Foundation

/// A spot where the user stays repeatedly but which isn't a place yet.
public struct Spot: Equatable, Sendable, Identifiable {
    public var lat: Double
    public var lon: Double
    public var visits: Int
    public var total: TimeInterval
    public var last: Date
    /// "near Peine", from the offline town list.
    public var town: String?

    public var id: String { String(format: "%.4f,%.4f", lat, lon) }
}

/// Proposes new places from stays (SPEC 7.2, Inbox "New place").
public enum SpotFinder {
    public static func spots(visits: [Visit], places: [Place], dismissed: [DismissedSpot], geodata: Geodata,
                             now: Date, window: TimeInterval = 30 * 24 * 3600, minVisits: Int = 3,
                             minTotal: TimeInterval = 3 * 3600, clusterRadius: Double = 150) -> [Spot] {
        let from = now.addingTimeInterval(-window)
        struct Cluster { var lat: Double; var lon: Double; var count: Int; var total: TimeInterval; var last: Date }
        var clusters: [Cluster] = []
        for v in visits {
            let end = v.departure ?? now
            let duration = end.timeIntervalSince(v.arrival)
            guard v.arrival >= from, duration >= 15 * 60 else { continue }
            if Geo.place(at: v.lat, v.lon, in: places, slack: 100) != nil { continue }
            if let i = clusters.firstIndex(where: { Geo.distance($0.lat, $0.lon, v.lat, v.lon) <= clusterRadius }) {
                var c = clusters[i]
                // Running mean keeps the centre on the spot as visits accumulate.
                c.lat = (c.lat * Double(c.count) + v.lat) / Double(c.count + 1)
                c.lon = (c.lon * Double(c.count) + v.lon) / Double(c.count + 1)
                c.count += 1
                c.total += duration
                c.last = max(c.last, end)
                clusters[i] = c
            } else {
                clusters.append(Cluster(lat: v.lat, lon: v.lon, count: 1, total: duration, last: end))
            }
        }
        return clusters
            .filter { $0.count >= minVisits || $0.total >= minTotal }
            .filter { c in
                !dismissed.contains { d in
                    (d.until.map { $0 > now } ?? true) && Geo.distance(d.lat, d.lon, c.lat, c.lon) <= 200
                }
            }
            .map { Spot(lat: $0.lat, lon: $0.lon, visits: $0.count, total: $0.total, last: $0.last,
                        town: geodata.townName(lat: $0.lat, lon: $0.lon)) }
            .sorted { $0.total > $1.total }
    }
}

/// Home-office prompts (SPEC 5.3): the morning question and the forgotten-stop reminders.
public enum HomeOfficePlanner {
    /// Whether the phone is at home, from the latest home geofence event.
    public static func isAtHome(events: [JournalEvent]) -> Bool {
        guard let last = events.chronological().last(where: {
            ($0.kind == .enterPlace || $0.kind == .exitPlace) && $0.placeID == Place.homeID
        }) else { return false }
        return last.kind == .enterPlace
    }

    /// When to ask "Working from home today?": the next workday at `hour:minute`, only while
    /// at home and nothing was worked that day. Leaving home cancels it (the caller reschedules
    /// after every change).
    public static func morningQuestion(now: Date, atHome: Bool, timeline: Timeline, calendar: WaybookCalendar,
                                       hour: Int, minute: Int, isWorkday: (DayKey) -> Bool) -> Date? {
        guard atHome else { return nil }
        var day = calendar.dayKey(now)
        for _ in 0..<8 {
            let ask = calendar.date(day, hour: hour, minute: minute)
            let worked = timeline.totals(in: calendar.dayInterval(day), now: now).active > 0
                || timeline.running != nil
            if ask > now && isWorkday(day) && !(day == calendar.dayKey(now) && worked) {
                return ask
            }
            day = calendar.adding(days: 1, to: day)
        }
        return nil
    }

    /// Home office still running at `hour` (20:00): remind once.
    public static func eveningReminder(running: Segment?, now: Date, calendar: WaybookCalendar, hour: Int = 20) -> Date? {
        guard let running, running.isHomeOffice || (running.kind == .break && running.placeID == Place.homeID) else { return nil }
        let at = calendar.date(calendar.dayKey(running.start), hour: hour)
        return at > now ? at : nil
    }
}
