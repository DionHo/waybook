import Foundation

/// What the offline presentation (SPEC 9) shows, written as data.js next to the template's
/// index.html. A script rather than JSON: browsers don't load JSON from file:// pages.
public struct PresentationData: Codable, Equatable, Sendable {
    public var title: String
    public var subtitle: String
    /// "de" or "en", for the page's lang attribute.
    public var lang: String
    /// The template's own words in the phone's language.
    public var labels: [String: String]
    /// "12 days", "1,234 km", "312 photos".
    public var stats: [String]
    public var overview: PresentationMap?
    public var days: [PresentationDay]
    public var createdAt: String

    public init(title: String, subtitle: String, lang: String, labels: [String: String] = [:], stats: [String] = [],
                overview: PresentationMap? = nil, days: [PresentationDay] = [], createdAt: String = "") {
        self.title = title
        self.subtitle = subtitle
        self.lang = lang
        self.labels = labels
        self.stats = stats
        self.overview = overview
        self.days = days
        self.createdAt = createdAt
    }

    public func script() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = String(decoding: try encoder.encode(self), as: UTF8.self)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return "window.WAYBOOK = \(json);\n"
    }
}

/// A map image with the route and stops in its pixels; the page draws them on top, so the
/// route can be animated.
public struct PresentationMap: Codable, Equatable, Sendable {
    public var file: String
    public var w: Int
    public var h: Int
    /// [[x, y], …] in image pixels.
    public var route: [[Double]]
    public var stops: [PresentationStop]

    public init(file: String, w: Int, h: Int, route: [[Double]], stops: [PresentationStop]) {
        self.file = file
        self.w = w
        self.h = h
        self.route = route
        self.stops = stops
    }
}

public struct PresentationStop: Codable, Equatable, Sendable {
    public var name: String?
    public var time: String?
    public var x: Double
    public var y: Double
    /// Index into the route where the stop is reached.
    public var at: Int

    public init(name: String?, time: String?, x: Double, y: Double, at: Int) {
        self.name = name
        self.time = time
        self.x = x
        self.y = y
        self.at = at
    }
}

public struct PresentationDay: Codable, Equatable, Sendable {
    /// "2026-08-03"
    public var date: String
    /// "Monday, 3 August"
    public var title: String
    /// "Bergen → Flåm"
    public var places: String
    /// "212 km · car 180 km · on foot 6 km"
    public var summary: String?
    public var map: PresentationMap?
    /// Text, photos and videos by time.
    public var entries: [PresentationEntry]

    public init(date: String, title: String, places: String, summary: String?, map: PresentationMap?, entries: [PresentationEntry]) {
        self.date = date
        self.title = title
        self.places = places
        self.summary = summary
        self.map = map
        self.entries = entries
    }
}

public struct PresentationEntry: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case text, photo, video
    }

    public var kind: Kind
    public var time: String
    /// Index into the day map's stops; nil = on the way.
    public var stop: Int?
    public var text: String?
    public var file: String?
    public var poster: String?
    public var w: Int?
    public var h: Int?
    public var duration: Double?

    public init(kind: Kind, time: String, stop: Int?, text: String? = nil, file: String? = nil, poster: String? = nil,
                w: Int? = nil, h: Int? = nil, duration: Double? = nil) {
        self.kind = kind
        self.time = time
        self.stop = stop
        self.text = text
        self.file = file
        self.poster = poster
        self.w = w
        self.h = h
        self.duration = duration
    }
}

/// A photo or video as exported into the presentation's media folder.
public struct PresentationMedia: Sendable {
    public var item: MediaItem
    public var file: String
    public var poster: String?
    public var width: Int
    public var height: Int
    public var duration: TimeInterval?

    public init(item: MediaItem, file: String, poster: String? = nil, width: Int, height: Int, duration: TimeInterval? = nil) {
        self.item = item
        self.file = file
        self.poster = poster
        self.width = width
        self.height = height
        self.duration = duration
    }
}

/// A rendered map image and where positions land on it.
public struct RenderedMap: Sendable {
    public var file: String
    public var width: Int
    public var height: Int
    /// (lat, lon) → (x, y) in image pixels.
    public var project: @Sendable (Double, Double) -> (Double, Double)

    public init(file: String, width: Int, height: Int, project: @escaping @Sendable (Double, Double) -> (Double, Double)) {
        self.file = file
        self.width = width
        self.height = height
        self.project = project
    }
}

/// Formatting in the phone's language.
public struct PresentationText: Sendable {
    public var dayTitle: @Sendable (DayKey) -> String
    public var time: @Sendable (Date) -> String
    /// Metres → "212 km".
    public var distance: @Sendable (Double) -> String
    public var mode: @Sendable (TransportMode) -> String

    public init(dayTitle: @escaping @Sendable (DayKey) -> String, time: @escaping @Sendable (Date) -> String,
                distance: @escaping @Sendable (Double) -> String, mode: @escaping @Sendable (TransportMode) -> String) {
        self.dayTitle = dayTitle
        self.time = time
        self.distance = distance
        self.mode = mode
    }
}

public enum PresentationBuilder {
    /// Days without anything to show (no track, stop, note or photo) are left out.
    public static func days(_ diary: [DiaryDay], media: [PresentationMedia], maps: [DayKey: RenderedMap],
                            text: PresentationText) -> [PresentationDay] {
        let byDay = MediaMatcher.byDay(media.map(\.item), days: diary)
        let files = Dictionary(media.map { ($0.item.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [PresentationDay] = []
        for day in diary {
            let items = (byDay[day.day] ?? []).compactMap { files[$0.id] }
            var entries: [(Date, PresentationEntry)] = []
            for note in day.notes {
                guard let t = note.text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
                entries.append((note.date, PresentationEntry(kind: .text, time: text.time(note.date),
                                                             stop: MediaMatcher.stop(at: note.date, in: day), text: t)))
            }
            for m in items {
                entries.append((m.item.date, PresentationEntry(kind: m.item.isVideo ? .video : .photo, time: text.time(m.item.date),
                                                               stop: MediaMatcher.stop(for: m.item, in: day), file: m.file,
                                                               poster: m.poster, w: m.width, h: m.height,
                                                               duration: m.duration.map { ($0 * 10).rounded() / 10 })))
            }
            let map = maps[day.day].map { self.map(day, rendered: $0, text: text) }
            guard !entries.isEmpty || map != nil else { continue }
            entries.sort { $0.0 < $1.0 }
            out.append(PresentationDay(date: day.day.description, title: text.dayTitle(day.day),
                                       places: day.placeNames.joined(separator: " → "),
                                       summary: summary(day, text: text), map: map, entries: entries.map(\.1)))
        }
        return out
    }

    /// "212 km · Car 180 km · On foot 6 km"
    static func summary(_ day: DiaryDay, text: PresentationText) -> String? {
        guard day.distance >= 500 else { return nil }
        var parts = [text.distance(day.distance)]
        for (mode, metres) in day.distances.sorted(by: { $0.value > $1.value }) where metres >= 500 {
            parts.append("\(text.mode(mode)) \(text.distance(metres))")
        }
        return parts.prefix(4).joined(separator: " · ")
    }

    /// The day's route and stops on its map. Without a track, the stops joined in order
    /// stand in for the route.
    static func map(_ day: DiaryDay, rendered: RenderedMap, text: PresentationText) -> PresentationMap {
        var timed: [(Date, Double, Double)] = day.route.map { ($0.t, $0.lat, $0.lon) }
        if timed.count < 2 {
            timed = day.stops.map { ($0.start, $0.lat, $0.lon) }
        }
        let route = timed.map { point(rendered.project($0.1, $0.2)) }
        let stops = day.stops.map { s -> PresentationStop in
            let (x, y) = rendered.project(s.lat, s.lon)
            let at = timed.indices.min(by: { abs(timed[$0].0.timeIntervalSince(s.start)) < abs(timed[$1].0.timeIntervalSince(s.start)) }) ?? 0
            return PresentationStop(name: s.name, time: "\(text.time(s.start))–\(text.time(s.end))",
                                    x: round1(x), y: round1(y), at: at)
        }
        return PresentationMap(file: rendered.file, w: rendered.width, h: rendered.height, route: route, stops: stops)
    }

    /// All days on one map: every day's route, one stop per place where a day ended.
    public static func overview(_ diary: [DiaryDay], rendered: RenderedMap, maxPoints: Int = 2500) -> PresentationMap {
        var points: [TrackPoint] = []
        var stops: [(DiaryStop, Date)] = []
        for day in diary {
            points += day.route.isEmpty ? day.stops.map { TrackPoint(t: $0.start, lat: $0.lat, lon: $0.lon) } : day.route
            if let last = day.stops.last(where: { $0.name != nil }), stops.last?.0.name != last.name {
                stops.append((last, last.start))
            }
        }
        if let first = diary.first?.stops.first(where: { $0.name != nil }), stops.first?.0.name != first.name {
            stops.insert((first, first.start), at: 0)
        }
        let route = Polyline.simplify(points, tolerance: 50, maxPoints: maxPoints)
        let mapped = stops.map { s, date -> PresentationStop in
            let (x, y) = rendered.project(s.lat, s.lon)
            let at = route.indices.min(by: { abs(route[$0].t.timeIntervalSince(date)) < abs(route[$1].t.timeIntervalSince(date)) }) ?? 0
            return PresentationStop(name: s.name, time: nil, x: round1(x), y: round1(y), at: at)
        }
        return PresentationMap(file: rendered.file, w: rendered.width, h: rendered.height,
                               route: route.map { point(rendered.project($0.lat, $0.lon)) }, stops: mapped)
    }

    /// The area a map should show: every point plus a margin, at least `minSpan` metres
    /// across, so a lazy day at the beach isn't drawn at street level.
    public static func region(_ coordinates: [(Double, Double)], margin: Double = 0.15,
                              minSpan: Double = 2000) -> (lat: Double, lon: Double, latSpan: Double, lonSpan: Double)? {
        guard let first = coordinates.first else { return nil }
        var minLat = first.0, maxLat = first.0, minLon = first.1, maxLon = first.1
        for (lat, lon) in coordinates {
            minLat = min(minLat, lat)
            maxLat = max(maxLat, lat)
            minLon = min(minLon, lon)
            maxLon = max(maxLon, lon)
        }
        let lat = (minLat + maxLat) / 2
        let lon = (minLon + maxLon) / 2
        let minLatSpan = minSpan / 110_540
        let minLonSpan = minSpan / (111_320 * max(0.01, cos(lat * .pi / 180)))
        let latSpan = min(170, max(minLatSpan, (maxLat - minLat) * (1 + 2 * margin)))
        let lonSpan = min(360, max(minLonSpan, (maxLon - minLon) * (1 + 2 * margin)))
        return (lat, lon, latSpan, lonSpan)
    }

    private static func point(_ p: (Double, Double)) -> [Double] { [round1(p.0), round1(p.1)] }

    private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
}
