import Foundation

/// Segments and trips derived from raw events, before the user's corrections.
public struct DerivedTimeline: Equatable, Sendable {
    public var segments: [Segment]
    public var trips: [Trip]

    public init(segments: [Segment] = [], trips: [Trip] = []) {
        self.segments = segments
        self.trips = trips
    }
}

/// Rules that turn raw events into segments. Pure and deterministic: the phone and the
/// watch derive the same result from the same events, and segment ids are derived from the
/// event that opened them, so corrections keyed by id survive a rebuild.
public struct TimelineBuilder: Sendable {
    public var places: [Place]
    public var calendar: WaybookCalendar
    /// A segment still running on a later day was forgotten; it ends at this hour of its
    /// start day (the end of the reporting window, SPEC 6.1).
    public var autoCloseHour: Int
    /// "A later day" starts at this hour, so night work ending at 01:15 isn't cut at midnight.
    public var dayBoundaryHour: Int = 4
    /// Gaps up to this long between two active segments on one day become breaks.
    public var maxGapBreak: TimeInterval
    /// Railway, station and airport data for the transport guess.
    public var geodata: Geodata
    /// A tap that switches what is running (work, home office, travel) this soon after the
    /// last one was a slip: the entries fold into one (the owner's case, 2026-12-07: tapping
    /// between work and home office on the watch).
    public var switchGrace: TimeInterval = 120

    public init(places: [Place], calendar: WaybookCalendar = WaybookCalendar(),
                autoCloseHour: Int = 22, maxGapBreak: TimeInterval = 3 * 3600, geodata: Geodata = .none) {
        self.places = places
        self.calendar = calendar
        self.autoCloseHour = autoCloseHour
        self.maxGapBreak = maxGapBreak
        self.geodata = geodata
    }

    /// - Parameters:
    ///   - location: raw location data for an interval; trips are split into legs from it.
    ///     Without it only the events count.
    ///   - cache: keeps the legs of finished trips between builds.
    public func build(_ events: [JournalEvent], now: Date,
                      location: ((DateInterval) -> LocationData)? = nil, cache: LegCache? = nil) -> DerivedTimeline {
        let sorted = events.chronological()
        var machine = TimelineMachine(builder: self)
        for event in sorted {
            machine.apply(event)
        }
        machine.finish(now: now)
        var segments = machine.rawSegments()
        let trips = machine.allTrips()
        if let location {
            let answers = sorted.filter { $0.kind == .driverAnswer }
            let cuts = segments.map { ($0.start, $0.end ?? .distantFuture) }
            for trip in trips {
                for candidate in tripSegments(trip, location: location, cache: cache, answers: answers, now: now) {
                    segments.append(contentsOf: Timeline.subtract(candidate, cuts: cuts))
                }
            }
        }
        segments.sort { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        return DerivedTimeline(segments: machine.insertGapBreaks(segments), trips: trips)
    }

    /// Detected segments for the parts of a trip that no event explains.
    func tripSegments(_ trip: Trip, location: (DateInterval) -> LocationData, cache: LegCache?,
                      answers: [JournalEvent], now: Date) -> [Segment] {
        let end = trip.end ?? max(now, trip.start)
        guard end > trip.start else { return [] }
        let interval = DateInterval(start: trip.start, end: end)
        let data = location(interval)
        let pointCount = data.points.filter { interval.contains($0.t) }.count
        guard pointCount >= 2 || data.visits.contains(where: { $0.arrival < end && ($0.departure ?? now) > trip.start }) else {
            return []
        }
        let key = "\(trip.id)|\(trip.start.timeIntervalSince1970)|\(trip.end?.timeIntervalSince1970 ?? -1)|"
            + "\(data.points.count)|\(data.visits.count)|\(data.motion.count)|\(places.count)"
        let legs: [Leg]
        if trip.end != nil, let cached = cache?.legs(for: key) {
            legs = cached
        } else {
            legs = TripAnalyzer(places: places, geodata: geodata).legs(location: data, interval: interval)
            if trip.end != nil { cache?.store(legs, for: key) }
        }
        return legs.map { leg in
            let id = "k\(Int(leg.start.timeIntervalSince1970))"
            let open = trip.end == nil && leg.end >= end
            switch leg.kind {
            case .travel(let mode, _):
                // Only car legs ask "did you drive?"; train and plane count as passenger.
                var drove: Bool?
                if mode == .car,
                   let answer = answers.last(where: { a in a.refDate.map { $0 >= leg.start && $0 < leg.end } ?? false }) {
                    drove = answer.value == "driver"
                }
                return Segment(id: id, start: leg.start, end: open ? nil : leg.end, kind: .travel, transport: mode,
                               drove: drove, state: .detected, source: .track)
            case .stay(_, _, let placeID):
                let place = places.first { $0.id == placeID }
                let overnight = calendar.minutesSinceMidnight(leg.start) >= 18 * 60
                    && (leg.end >= autoClose(for: leg.start) || calendar.dayKey(leg.end) != calendar.dayKey(leg.start))
                let isPrivate = place?.kind == .home || place?.kind == .private || overnight
                return Segment(id: id, start: leg.start, end: open ? nil : leg.end, kind: isPrivate ? .private : .work,
                               placeID: placeID, state: .detected, source: .track)
            }
        }
    }

    func autoClose(for start: Date) -> Date {
        let day = calendar.dayKey(start)
        let cutoff = calendar.date(day, hour: autoCloseHour)
        return cutoff > start ? cutoff : calendar.dayInterval(day).end
    }
}

/// What to go back to when a pause ends.
struct ResumeTarget: Equatable, Sendable {
    var kind: SegmentKind
    var placeID: String?
}

/// The state machine behind `TimelineBuilder`, also used to project the watch's own events
/// on top of the phone's last snapshot.
struct TimelineMachine {
    let builder: TimelineBuilder
    let places: [String: Place]

    var closed: [Segment] = []
    var trips: [Trip] = []
    var open: Segment?
    var resume: ResumeTarget?
    var trip: Trip?
    /// When the open segment's kind was last chosen by a tap (it may have folded earlier
    /// taps in, so its start is older).
    var lastTap: (segmentID: String, date: Date)?

    init(builder: TimelineBuilder) {
        self.builder = builder
        var byID: [String: Place] = [:]
        for p in builder.places { byID[p.id] = p }
        places = byID
    }

    private var calendar: WaybookCalendar { builder.calendar }

    mutating func apply(_ e: JournalEvent) {
        closeIfForgotten(before: e.date)
        switch e.kind {
        case .startWork:
            switchOrStart(e, kind: .work, placeID: e.placeID)
        case .startHomeOffice:
            switchOrStart(e, kind: .work, placeID: Place.homeID)
        case .pause:
            guard let o = open, o.kind.isActive else { return }
            resume = ResumeTarget(kind: o.kind, placeID: o.placeID)
            close(at: e.date)
            open = makeSegment(e, kind: .break, placeID: o.placeID, state: .confirmed)
        case .resume:
            guard let o = open, o.kind == .break, let r = resume else { return }
            close(at: e.date)
            open = makeSegment(e, kind: r.kind, placeID: r.placeID, state: .confirmed)
            resume = nil
        case .stop:
            close(at: e.date)
            resume = nil
        case .startTrip:
            if trip == nil {
                trip = Trip(id: "t" + e.id, start: e.date, end: nil, state: .confirmed)
            }
            switchOrStart(e, kind: .travel, placeID: nil)
        case .startTravel:
            switchOrStart(e, kind: .travel, placeID: nil)
        case .endTrip:
            if var t = trip {
                t.end = e.date
                trips.append(t)
                trip = nil
            }
            close(at: e.date)
            resume = nil
        case .enterPlace:
            guard let id = e.placeID, let place = places[id], place.kind.isWorkplace else { return }
            if let o = open {
                if o.kind == .work, o.source == .geofence, o.placeID != id {
                    // Moved from one detected workplace to another.
                    close(at: e.date)
                    open = makeSegment(e, kind: .work, placeID: id, state: .detected)
                } else if o.kind == .break, let r = resume, r.placeID == id {
                    // Back from a pause taken outside: carry on.
                    close(at: e.date)
                    open = makeSegment(e, kind: r.kind, placeID: id, state: .detected)
                    resume = nil
                }
                // Anything started by hand wins over the geofence.
            } else {
                open = makeSegment(e, kind: .work, placeID: id, state: .detected)
            }
        case .exitPlace:
            guard let id = e.placeID, let o = open else { return }
            // A pause keeps running when leaving (lunch outside); only active time stops.
            if o.kind.isActive, o.placeID == id {
                close(at: e.date, detectedEnd: true)
                resume = nil
            }
        case .tripDetectedStart:
            if trip == nil {
                trip = Trip(id: "t" + e.id, start: e.date, end: nil, state: .detected)
            }
        case .tripDetectedEnd:
            if var t = trip, t.state == .detected {
                t.end = e.date
                trips.append(t)
                trip = nil
            }
        case .note, .driverAnswer, .vacationStart, .vacationEnd:
            return
        }
    }

    mutating func finish(now: Date) {
        closeIfForgotten(before: now)
    }

    func result() -> DerivedTimeline {
        var segments = rawSegments()
        segments.sort { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        return DerivedTimeline(segments: insertGapBreaks(segments), trips: allTrips())
    }

    func rawSegments() -> [Segment] {
        var segments = closed
        if let open { segments.append(open) }
        return segments
    }

    func allTrips() -> [Trip] {
        var allTrips = trips
        if let trip { allTrips.append(trip) }
        return allTrips
    }

    // MARK: helpers

    /// Starts what the tap asks for. When the running entry was itself chosen by a tap less
    /// than `switchGrace` ago, the tap corrects it instead: one entry from the first tap on,
    /// of the last tap's kind and place, with the last tap's id.
    private mutating func switchOrStart(_ e: JournalEvent, kind: SegmentKind, placeID: String?) {
        if let o = open, o.kind.isActive, o.state == .confirmed, o.source.isManual, e.date >= o.start {
            let since = lastTap?.segmentID == o.id ? lastTap!.date : o.start
            if e.date.timeIntervalSince(since) <= builder.switchGrace {
                open = Segment(id: "s" + e.id, start: o.start, end: nil, kind: kind, placeID: placeID,
                               state: .confirmed, source: e.device.entrySource)
                lastTap = ("s" + e.id, e.date)
                resume = nil
                return
            }
        }
        close(at: e.date)
        resume = nil
        open = makeSegment(e, kind: kind, placeID: placeID, state: .confirmed)
        lastTap = ("s" + e.id, e.date)
    }

    private func makeSegment(_ e: JournalEvent, kind: SegmentKind, placeID: String?, state: EntryState) -> Segment {
        Segment(id: "s" + e.id, start: e.date, end: nil, kind: kind, placeID: placeID,
                state: state, source: e.isManual ? e.device.entrySource : .geofence)
    }

    private mutating func close(at date: Date, detectedEnd: Bool = false) {
        guard var o = open else { return }
        open = nil
        guard date > o.start else { return }
        o.end = date
        if detectedEnd, o.state == .confirmed {
            o.state = .detected
        }
        closed.append(o)
    }

    /// Something left running into a later day was forgotten: end it at the cut-off of its
    /// start day and leave it for the user to check.
    private mutating func closeIfForgotten(before date: Date) {
        guard let o = open else { return }
        // Home office ends at the window end the same evening (SPEC 5.3); elsewhere a
        // geofence or a later day ends it.
        let homeOffice = o.isHomeOffice || (o.kind == .break && o.placeID == Place.homeID)
        if homeOffice, date >= builder.autoClose(for: o.start) {
            close(at: builder.autoClose(for: o.start), detectedEnd: true)
            resume = nil
            return
        }
        let nextDay = calendar.adding(days: 1, to: calendar.dayKey(o.start))
        guard date >= calendar.date(nextDay, hour: builder.dayBoundaryHour) else { return }
        close(at: builder.autoClose(for: o.start), detectedEnd: true)
        resume = nil
    }

    func insertGapBreaks(_ segments: [Segment]) -> [Segment] {
        guard segments.count > 1 else { return segments }
        var result: [Segment] = [segments[0]]
        for next in segments.dropFirst() {
            let prev = result[result.count - 1]
            if prev.kind.isActive, next.kind.isActive, let prevEnd = prev.end,
               next.start > prevEnd, next.start.timeIntervalSince(prevEnd) <= builder.maxGapBreak,
               calendar.dayKey(prevEnd) == calendar.dayKey(next.start) {
                result.append(Segment(id: "g" + next.id, start: prevEnd, end: next.start, kind: .break,
                                      placeID: prev.placeID == next.placeID ? prev.placeID : nil,
                                      state: .detected, source: .geofence))
            }
            result.append(next)
        }
        return result
    }
}

/// Legs of finished trips, kept between builds (analysing a long track is the slow part).
public final class LegCache: @unchecked Sendable {
    private var store: [String: [Leg]] = [:]
    private let lock = NSLock()

    public init() {}

    func legs(for key: String) -> [Leg]? { lock.locked { store[key] } }

    func store(_ legs: [Leg], for key: String) { lock.locked { store[key] = legs } }
}
