import Foundation

/// One GPS fix. Recorded in detail only during trips (and by the watch while the phone is
/// away); never leaves the devices.
public struct TrackPoint: Codable, Hashable, Sendable {
    public var t: Date
    public var lat: Double
    public var lon: Double
    /// Horizontal accuracy in metres.
    public var acc: Double
    /// Metres per second; nil when the device didn't know.
    public var speed: Double?
    public var device: DeviceKind?

    public init(t: Date, lat: Double, lon: Double, acc: Double = 10, speed: Double? = nil, device: DeviceKind? = nil) {
        self.t = t
        self.lat = lat
        self.lon = lon
        self.acc = acc
        self.speed = speed
        self.device = device
    }
}

/// iOS's own notion of "stayed here for a while" (CLVisit), delivered all day at very low
/// battery cost. `departure == nil` while still there.
public struct Visit: Codable, Hashable, Sendable {
    public var arrival: Date
    public var departure: Date?
    public var lat: Double
    public var lon: Double
    public var acc: Double

    public init(arrival: Date, departure: Date?, lat: Double, lon: Double, acc: Double = 50) {
        self.arrival = arrival
        self.departure = departure
        self.lat = lat
        self.lon = lon
        self.acc = acc
    }
}

public enum MotionKind: String, Codable, CaseIterable, Sendable {
    case stationary, walking, running, cycling, automotive, unknown
}

/// What Core Motion thought the phone was doing (it keeps 7 days; the phone copies the
/// samples of each trip so the trip can still be analysed later).
public struct MotionSample: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var kind: MotionKind
    /// 0 low, 1 medium, 2 high.
    public var confidence: Int

    public init(start: Date, end: Date, kind: MotionKind, confidence: Int) {
        self.start = start
        self.end = end
        self.kind = kind
        self.confidence = confidence
    }
}

/// The raw location data a timeline build looks at.
public struct LocationData: Sendable {
    public var points: [TrackPoint]
    public var visits: [Visit]
    public var motion: [MotionSample]

    public init(points: [TrackPoint] = [], visits: [Visit] = [], motion: [MotionSample] = []) {
        self.points = points.sorted { $0.t < $1.t }
        self.visits = visits.sorted { $0.arrival < $1.arrival }
        self.motion = motion.sorted { $0.start < $1.start }
    }

    public static let empty = LocationData()

    public func points(in interval: DateInterval) -> [TrackPoint] {
        points.filter { interval.contains($0.t) }
    }
}

/// A spot the user said is no place worth naming ("Not a place"), or postponed ("Ask later").
public struct DismissedSpot: Codable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    /// nil = never ask again.
    public var until: Date?

    public init(lat: Double, lon: Double, until: Date?) {
        self.lat = lat
        self.lon = lon
        self.until = until
    }
}

public enum Geo {
    /// Great-circle distance in metres.
    public static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = (lat2 - lat1) * .pi / 180, dl = (lon2 - lon1) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    public static func distance(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        distance(a.lat, a.lon, b.lat, b.lon)
    }

    public static func distance(_ p: TrackPoint, _ place: Place) -> Double {
        distance(p.lat, p.lon, place.latitude, place.longitude)
    }

    /// The place with a circle that contains the position (with some slack for GPS noise);
    /// of several, the one whose containing circle has the nearest centre, so a small place
    /// inside a large site still wins there.
    public static func place(at lat: Double, _ lon: Double, in places: [Place], slack: Double = 50) -> Place? {
        places
            .compactMap { place -> (Place, Double)? in
                let inside = place.circles
                    .map { (distance(lat, lon, $0.latitude, $0.longitude), $0.radius) }
                    .filter { $0.0 <= $0.1 + slack }
                    .map(\.0)
                return inside.min().map { (place, $0) }
            }
            .min { $0.1 < $1.1 }?.0
    }
}
