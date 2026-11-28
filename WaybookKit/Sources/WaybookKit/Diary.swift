import Foundation

/// A place the holiday stayed at for a while.
public struct DiaryStop: Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var lat: Double
    public var lon: Double
    /// Your own place's name, else the nearest town (offline list); nil when neither is known.
    public var name: String?
    public var placeID: String?

    public init(start: Date, end: Date, lat: Double, lon: Double, name: String?, placeID: String? = nil) {
        self.start = start
        self.end = end
        self.lat = lat
        self.lon = lon
        self.name = name
        self.placeID = placeID
    }
}

/// One day of a holiday: where it went and what was noted.
public struct DiaryDay: Sendable {
    public var day: DayKey
    /// The part of the day inside the holiday.
    public var interval: DateInterval
    /// The track, thinned out for drawing.
    public var route: [TrackPoint]
    public var stops: [DiaryStop]
    /// Metres per way of moving.
    public var distances: [TransportMode: Double]
    public var notes: [Note]
    /// Metres along the track.
    public var distance: Double

    public init(day: DayKey, interval: DateInterval, route: [TrackPoint] = [], stops: [DiaryStop] = [],
                distances: [TransportMode: Double] = [:], notes: [Note] = [], distance: Double = 0) {
        self.day = day
        self.interval = interval
        self.route = route
        self.stops = stops
        self.distances = distances
        self.notes = notes
        self.distance = distance
    }

    /// "Bergen → Flåm": the stops' names in order, repeats dropped.
    public var placeNames: [String] {
        var names: [String] = []
        for s in stops {
            if let n = s.name, names.last != n { names.append(n) }
        }
        return names
    }

    public var isEmpty: Bool { route.isEmpty && stops.isEmpty && notes.isEmpty }

    /// Where the day was at `date`: the stop then, else the track point nearest in time
    /// (within 20 minutes).
    public func position(at date: Date) -> (lat: Double, lon: Double)? {
        if let s = stops.first(where: { date >= $0.start && date <= $0.end }) { return (s.lat, s.lon) }
        guard let p = route.min(by: { abs($0.t.timeIntervalSince(date)) < abs($1.t.timeIntervalSince(date)) }),
              abs(p.t.timeIntervalSince(date)) <= 20 * 60 else { return nil }
        return (p.lat, p.lon)
    }
}

/// Splits a holiday into days: stops, the track for the map, distances, notes.
public struct DiaryBuilder: Sendable {
    public var places: [Place]
    public var geodata: Geodata
    public var calendar: WaybookCalendar
    /// Points kept per day for drawing.
    public var maxRoutePoints = 1500

    public init(places: [Place], geodata: Geodata, calendar: WaybookCalendar) {
        self.places = places
        self.geodata = geodata
        self.calendar = calendar
    }

    public func days(_ vacation: Vacation, location: (DateInterval) -> LocationData, notes: [Note], now: Date) -> [DiaryDay] {
        let whole = vacation.interval(now: now)
        return vacation.days(calendar: calendar, now: now).map { key in
            let d = calendar.dayInterval(key)
            let start = max(d.start, whole.start)
            let interval = DateInterval(start: start, end: max(start, min(d.end, whole.end)))
            return day(key, interval: interval, data: location(interval), notes: notes)
        }
    }

    func day(_ key: DayKey, interval: DateInterval, data: LocationData, notes: [Note]) -> DiaryDay {
        let points = Self.usable(data.points(in: interval))
        var stops: [DiaryStop] = []
        var distances: [TransportMode: Double] = [:]
        if interval.duration > 0 {
            let legs = TripAnalyzer(places: places, geodata: geodata)
                .legs(location: LocationData(points: points, visits: data.visits, motion: data.motion), interval: interval)
            for leg in legs {
                switch leg.kind {
                case .travel(let mode, let distance):
                    if distance >= 100 { distances[mode, default: 0] += distance }
                case .stay(let lat, let lon, let placeID):
                    stops.append(DiaryStop(start: leg.start, end: leg.end, lat: lat, lon: lon,
                                           name: name(lat: lat, lon: lon, placeID: placeID), placeID: placeID))
                }
            }
        }
        let distance = zip(points, points.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }
        return DiaryDay(day: key, interval: interval,
                        route: Polyline.simplify(points, tolerance: 10, maxPoints: maxRoutePoints),
                        stops: Self.merged(stops), distances: distances,
                        notes: notes.filter { interval.contains($0.date) }.sorted { $0.date < $1.date },
                        distance: distance)
    }

    func name(lat: Double, lon: Double, placeID: String?) -> String? {
        if let id = placeID, let place = places.first(where: { $0.id == id }) { return place.name }
        return geodata.townName(lat: lat, lon: lon)
    }

    /// Fixes good enough to draw: Wi-Fi and cell positions jump around. Without any, the
    /// coarse ones (the watch's) are better than nothing.
    static func usable(_ points: [TrackPoint]) -> [TrackPoint] {
        let good = points.filter { $0.acc <= 100 }
        return good.count >= 2 ? good : points.filter { $0.acc <= 300 }
    }

    /// Walking around one town makes many small stops; consecutive ones with the same name
    /// within 3 km become one, placed where the longest of them was.
    static func merged(_ stops: [DiaryStop]) -> [DiaryStop] {
        var out: [DiaryStop] = []
        var longest: [TimeInterval] = []
        for s in stops {
            let length = s.end.timeIntervalSince(s.start)
            if let last = out.last, let name = s.name, last.name == name,
               Geo.distance(last.lat, last.lon, s.lat, s.lon) <= 3000 {
                let i = out.count - 1
                out[i].end = max(last.end, s.end)
                if length > longest[i] {
                    out[i].lat = s.lat
                    out[i].lon = s.lon
                    out[i].placeID = s.placeID
                    longest[i] = length
                }
            } else {
                out.append(s)
                longest.append(length)
            }
        }
        return out
    }
}

public enum Polyline {
    /// Douglas–Peucker in metres: drops points closer than `tolerance` to the line through
    /// their neighbours.
    public static func simplify(_ pts: [TrackPoint], tolerance: Double) -> [TrackPoint] {
        guard pts.count > 2 else { return pts }
        let lat0 = pts.map(\.lat).reduce(0, +) / Double(pts.count)
        let k = cos(lat0 * .pi / 180)
        let xy = pts.map { ($0.lon * 111_320 * k, $0.lat * 110_540) }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            var maxD = 0.0
            var index = a
            for i in (a + 1)..<b {
                let d = distance(xy[i], xy[a], xy[b])
                if d > maxD {
                    maxD = d
                    index = i
                }
            }
            if maxD > tolerance {
                keep[index] = true
                stack.append((a, index))
                stack.append((index, b))
            }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    /// As above, with the tolerance doubled until at most `maxPoints` are left.
    public static func simplify(_ pts: [TrackPoint], tolerance: Double, maxPoints: Int) -> [TrackPoint] {
        var t = tolerance
        var out = simplify(pts, tolerance: t)
        while out.count > max(2, maxPoints) {
            t *= 2
            out = simplify(pts, tolerance: t)
        }
        return out
    }

    private static func distance(_ p: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let dx = b.0 - a.0, dy = b.1 - a.1
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.0 - a.0, p.1 - a.1) }
        let t = max(0, min(1, ((p.0 - a.0) * dx + (p.1 - a.1) * dy) / len2))
        return hypot(p.0 - (a.0 + t * dx), p.1 - (a.1 + t * dy))
    }
}

// MARK: - Media

/// A photo or video from the Photos library or Synology Photos, as far as matching needs it.
public struct MediaItem: Hashable, Sendable, Identifiable {
    public var id: String
    public var date: Date
    public var lat: Double?
    public var lon: Double?
    public var isVideo: Bool
    public var favorite: Bool

    public init(id: String, date: Date, lat: Double? = nil, lon: Double? = nil, isVideo: Bool = false, favorite: Bool = false) {
        self.id = id
        self.date = date
        self.lat = lat
        self.lon = lon
        self.isVideo = isVideo
        self.favorite = favorite
    }
}

public enum MediaMatcher {
    /// The stop something belongs to: the one it happened during (15 minutes slack, the
    /// closest one wins), else the nearest within 1 km of where a photo was taken; nil = on
    /// the way.
    public static func stop(at date: Date, lat: Double? = nil, lon: Double? = nil, in day: DiaryDay) -> Int? {
        let slack: TimeInterval = 15 * 60
        func gap(_ s: DiaryStop) -> TimeInterval {
            if date < s.start { return s.start.timeIntervalSince(date) }
            if date > s.end { return date.timeIntervalSince(s.end) }
            return 0
        }
        if let best = day.stops.indices.min(by: { gap(day.stops[$0]) < gap(day.stops[$1]) }),
           gap(day.stops[best]) <= slack {
            return best
        }
        if let lat, let lon,
           let best = day.stops.indices.min(by: {
               Geo.distance(lat, lon, day.stops[$0].lat, day.stops[$0].lon) < Geo.distance(lat, lon, day.stops[$1].lat, day.stops[$1].lon)
           }),
           Geo.distance(lat, lon, day.stops[best].lat, day.stops[best].lon) <= 1000 {
            return best
        }
        return nil
    }

    public static func stop(for item: MediaItem, in day: DiaryDay) -> Int? {
        stop(at: item.date, lat: item.lat, lon: item.lon, in: day)
    }

    /// The items of each day, by time; items outside the holiday are left out.
    public static func byDay(_ items: [MediaItem], days: [DiaryDay]) -> [DayKey: [MediaItem]] {
        var out: [DayKey: [MediaItem]] = [:]
        for item in items.sorted(by: { $0.date < $1.date }) {
            guard let day = days.first(where: { item.date >= $0.interval.start && item.date < $0.interval.end }) else { continue }
            out[day.day, default: []].append(item)
        }
        return out
    }

    /// What goes into the presentation by default: favourites only if asked, minus the
    /// ones left out by hand.
    public static func selected(_ items: [MediaItem], options: VacationEdit) -> [MediaItem] {
        let excluded = Set(options.excludedMedia)
        return items.filter { !excluded.contains($0.id) && (!options.favoritesOnly || $0.favorite) }
    }
}
