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

    public init(places: [Place], calendar: WaybookCalendar = WaybookCalendar(),
                autoCloseHour: Int = 22, maxGapBreak: TimeInterval = 3 * 3600) {
        self.places = places
        self.calendar = calendar
        self.autoCloseHour = autoCloseHour
        self.maxGapBreak = maxGapBreak
    }

    public func build(_ events: [JournalEvent], now: Date) -> DerivedTimeline {
        var machine = TimelineMachine(builder: self)
        for event in events.chronological() {
            machine.apply(event)
        }
        machine.finish(now: now)
        return machine.result()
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
            close(at: e.date)
            resume = nil
            open = makeSegment(e, kind: .work, placeID: e.placeID, state: .confirmed)
        case .startHomeOffice:
            close(at: e.date)
            resume = nil
            open = makeSegment(e, kind: .work, placeID: Place.homeID, state: .confirmed)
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
            close(at: e.date)
            resume = nil
            open = makeSegment(e, kind: .travel, placeID: nil, state: .confirmed)
        case .startTravel:
            close(at: e.date)
            resume = nil
            open = makeSegment(e, kind: .travel, placeID: nil, state: .confirmed)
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
        case .note:
            return
        }
    }

    mutating func finish(now: Date) {
        closeIfForgotten(before: now)
    }

    func result() -> DerivedTimeline {
        var segments = closed
        if let open { segments.append(open) }
        segments.sort { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        segments = insertGapBreaks(segments)
        var allTrips = trips
        if let trip { allTrips.append(trip) }
        return DerivedTimeline(segments: segments, trips: allTrips)
    }

    // MARK: helpers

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
        let nextDay = calendar.adding(days: 1, to: calendar.dayKey(o.start))
        guard date >= calendar.date(nextDay, hour: builder.dayBoundaryHour) else { return }
        close(at: builder.autoClose(for: o.start), detectedEnd: true)
        resume = nil
    }

    private func insertGapBreaks(_ segments: [Segment]) -> [Segment] {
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
