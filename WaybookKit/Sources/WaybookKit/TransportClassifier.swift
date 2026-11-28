import Foundation

/// What a travel leg looked like, as far as the transport guess cares.
public struct LegFeatures: Equatable, Sendable {
    public var duration: TimeInterval = 0
    public var distance: Double = 0
    public var medianSpeed: Double = 0
    public var p90Speed: Double = 0
    /// Share of moving points within ~50–100 m of a railway line (0…1).
    public var railFraction: Double = 0
    /// Stops of 30 s or more within 300 m of a station.
    public var stationStops = 0
    /// Highest speed implied by a gap of 10 min or more without fixes (flights go dark).
    public var gapSpeed: Double = 0
    public var startNearAirport = false
    public var endNearAirport = false
    /// Seconds per Core Motion activity during the leg.
    public var motion: [MotionKind: TimeInterval] = [:]
    public var pointCount = 0

    public init() {}

    func motionShare(_ kind: MotionKind) -> Double {
        let total = motion.values.reduce(0, +)
        return total > 0 ? (motion[kind] ?? 0) / total : 0
    }
}

/// The initial guess of how a leg was travelled (SPEC 5.1). Always `detected`; one tap
/// corrects it.
public enum TransportClassifier {
    public static func features(points: [TrackPoint], motion: [MotionSample], geodata: Geodata,
                                start: Date, end: Date) -> LegFeatures {
        var f = LegFeatures()
        f.duration = end.timeIntervalSince(start)
        let pts = points.filter { $0.acc <= 200 }
        f.pointCount = pts.count
        guard pts.count >= 2 else {
            f.motion = motionTimes(motion, start, end)
            return f
        }

        var speeds: [Double] = []
        var stops = 0
        var stopStart: Date?
        var railHits = 0, moving = 0
        for (i, p) in pts.enumerated() {
            let speed: Double
            if let s = p.speed, s >= 0 {
                speed = s
            } else if i > 0 {
                let dt = p.t.timeIntervalSince(pts[i - 1].t)
                speed = dt > 0 ? Geo.distance(pts[i - 1], p) / dt : 0
            } else {
                speed = 0
            }
            if i > 0 {
                let prev = pts[i - 1]
                let d = Geo.distance(prev, p)
                f.distance += d
                let dt = p.t.timeIntervalSince(prev.t)
                if dt >= 600 { f.gapSpeed = max(f.gapSpeed, d / dt) }
            }
            speeds.append(speed)
            if speed > 2 {
                moving += 1
                if geodata.rail?.isNear(lat: p.lat, lon: p.lon) == true { railHits += 1 }
            }
            // A stop: below 0.7 m/s for 30 s or more.
            if speed < 0.7 {
                if stopStart == nil { stopStart = p.t }
            } else if let s = stopStart {
                if p.t.timeIntervalSince(s) >= 30, geodata.stations?.nearest(lat: p.lat, lon: p.lon, within: 300) != nil {
                    stops += 1
                }
                stopStart = nil
            }
        }
        let sorted = speeds.sorted()
        f.medianSpeed = sorted[sorted.count / 2]
        f.p90Speed = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
        f.railFraction = moving > 0 ? Double(railHits) / Double(moving) : 0
        f.stationStops = stops
        if let airports = geodata.airports, let first = pts.first, let last = pts.last {
            f.startNearAirport = airports.nearest(lat: first.lat, lon: first.lon, within: 5_000) != nil
            f.endNearAirport = airports.nearest(lat: last.lat, lon: last.lon, within: 5_000) != nil
        }
        f.motion = motionTimes(motion, start, end)
        return f
    }

    public static func classify(_ f: LegFeatures) -> TransportMode {
        // Nothing to go on: say so rather than guess.
        if f.pointCount < 2 && f.motion.isEmpty { return .other }
        let averageSpeed = f.duration > 0 ? f.distance / f.duration : 0
        // Flights: fast, often without fixes in between, between airports.
        if f.p90Speed > 70 || f.gapSpeed > 70
            || (f.startNearAirport && f.endNearAirport && f.distance > 150_000 && averageSpeed > 45) {
            return .plane
        }
        if f.motionShare(.walking) + f.motionShare(.running) > 0.6
            || (f.medianSpeed < 2.2 && f.p90Speed < 3.5 && f.motionShare(.automotive) < 0.3) {
            return .walk
        }
        if f.motionShare(.cycling) > 0.5
            || (f.medianSpeed >= 2.5 && f.medianSpeed <= 8 && f.p90Speed < 12 && f.motionShare(.automotive) < 0.2
                && f.railFraction < 0.5) {
            return .bike
        }
        // Along the tracks most of the way, and stopping at stations or going far.
        if f.railFraction >= 0.8 && (f.stationStops >= 1 || f.distance > 20_000) {
            return .train
        }
        if f.railFraction >= 0.6 && f.p90Speed > 44 {
            return .train
        }
        if f.medianSpeed > 3 || f.motionShare(.automotive) > 0.4 || averageSpeed > 4 {
            return .car
        }
        return .other
    }

    static func motionTimes(_ samples: [MotionSample], _ start: Date, _ end: Date) -> [MotionKind: TimeInterval] {
        var times: [MotionKind: TimeInterval] = [:]
        for s in samples where s.end > start && s.start < end && s.kind != .unknown {
            times[s.kind, default: 0] += min(s.end, end).timeIntervalSince(max(s.start, start))
        }
        return times
    }
}
