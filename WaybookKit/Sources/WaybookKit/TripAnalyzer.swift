import Foundation

/// A piece of a trip: on the way, or staying somewhere.
public struct Leg: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case travel(TransportMode, distance: Double)
        case stay(lat: Double, lon: Double, placeID: String?)
    }

    public var start: Date
    public var end: Date
    public var kind: Kind

    public init(start: Date, end: Date, kind: Kind) {
        self.start = start
        self.end = end
        self.kind = kind
    }

    public var isTravel: Bool {
        if case .travel = kind { return true }
        return false
    }
}

/// Splits a trip's track into stays and travel legs and guesses each leg's transport.
public struct TripAnalyzer: Sendable {
    public var places: [Place]
    public var geodata: Geodata
    /// A stay: at least this long within `stayRadius`.
    public var minStay: TimeInterval = 10 * 60
    public var stayRadius: Double = 150

    public init(places: [Place], geodata: Geodata) {
        self.places = places
        self.geodata = geodata
    }

    public func legs(location: LocationData, interval: DateInterval) -> [Leg] {
        let points = location.points(in: interval).filter { $0.acc <= 200 }
        var stays = stayIntervals(points)
        for v in location.visits {
            let end = v.departure ?? interval.end
            guard v.arrival < interval.end, end > interval.start, end.timeIntervalSince(v.arrival) >= minStay else { continue }
            stays.append((max(v.arrival, interval.start), min(end, interval.end), v.lat, v.lon))
        }
        stays = merge(stays.sorted { $0.0 < $1.0 })

        var legs: [Leg] = []
        var cursor = interval.start
        for stay in stays {
            if stay.0 > cursor {
                legs.append(travelLeg(from: cursor, to: stay.0, points: points, motion: location.motion))
            }
            let place = Geo.place(at: stay.2, stay.3, in: places)
            legs.append(Leg(start: max(stay.0, cursor), end: stay.1, kind: .stay(lat: stay.2, lon: stay.3, placeID: place?.id)))
            cursor = max(cursor, stay.1)
        }
        if cursor < interval.end {
            legs.append(travelLeg(from: cursor, to: interval.end, points: points, motion: location.motion))
        }
        return legs.filter { $0.end > $0.start }
    }

    private func travelLeg(from start: Date, to end: Date, points: [TrackPoint], motion: [MotionSample]) -> Leg {
        let inside = points.filter { $0.t >= start && $0.t <= end }
        let f = TransportClassifier.features(points: inside, motion: motion, geodata: geodata, start: start, end: end)
        return Leg(start: start, end: end, kind: .travel(TransportClassifier.classify(f), distance: f.distance))
    }

    /// Classic stay-point detection: from each point, the furthest run of points within the
    /// radius; long enough → a stay.
    private func stayIntervals(_ pts: [TrackPoint]) -> [(Date, Date, Double, Double)] {
        var result: [(Date, Date, Double, Double)] = []
        var i = 0
        while i < pts.count {
            var j = i + 1
            while j < pts.count && Geo.distance(pts[i], pts[j]) <= stayRadius { j += 1 }
            let last = pts[j - 1]
            if last.t.timeIntervalSince(pts[i].t) >= minStay {
                let slice = pts[i..<j]
                let lat = slice.map(\.lat).reduce(0, +) / Double(slice.count)
                let lon = slice.map(\.lon).reduce(0, +) / Double(slice.count)
                result.append((pts[i].t, last.t, lat, lon))
                i = j
            } else {
                i += 1
            }
        }
        return result
    }

    /// Overlapping stays (track and visits describing the same stop) become one.
    private func merge(_ stays: [(Date, Date, Double, Double)]) -> [(Date, Date, Double, Double)] {
        var out: [(Date, Date, Double, Double)] = []
        for s in stays {
            if let last = out.last, s.0 <= last.1.addingTimeInterval(120),
               Geo.distance(last.2, last.3, s.2, s.3) <= stayRadius * 2 {
                out[out.count - 1].1 = max(last.1, s.1)
            } else {
                out.append(s)
            }
        }
        return out
    }
}

/// Trips found afterwards in a track that arrived late (the watch's, after a day without the
/// phone): runs of fixes farther than `minDistance` from every anchor (home, work sites).
public enum TripDetector {
    public static func trips(in points: [TrackPoint], anchors: [Place], minDistance: Double) -> [DateInterval] {
        guard !anchors.isEmpty else { return [] }
        let sorted = points.sorted { $0.t < $1.t }
        func far(_ p: TrackPoint) -> Bool { anchors.allSatisfy { Geo.distance(p, $0) > minDistance } }
        var result: [DateInterval] = []
        var runStart: Int?
        for (i, p) in sorted.enumerated() {
            if far(p) {
                if runStart == nil { runStart = i }
            } else if let s = runStart {
                // From the last fix near an anchor to the first one back.
                let start = s > 0 ? sorted[s - 1].t : sorted[s].t
                result.append(DateInterval(start: start, end: p.t))
                runStart = nil
            }
        }
        if let s = runStart, let last = sorted.last {
            let start = s > 0 ? sorted[s - 1].t : sorted[s].t
            if last.t > start { result.append(DateInterval(start: start, end: last.t)) }
        }
        return result
    }
}
