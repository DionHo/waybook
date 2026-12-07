import Foundation

public struct PlaceSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: PlaceKind

    public init(id: String, name: String, kind: PlaceKind) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

/// What the phone tells the watch after every change (via the application context).
public struct WatchSnapshot: Codable, Equatable, Sendable {
    public var generatedAt: Date
    public var dayStart: Date
    public var weekStart: Date
    /// The running segment, if any.
    public var current: Segment?
    /// While on a break started by pause: what resume goes back to.
    public var resumeKind: SegmentKind?
    public var resumePlaceID: String?
    public var tripActive: Bool
    /// Working time today / this week, without the running segment.
    public var todayCompleted: TimeInterval
    public var weekCompleted: TimeInterval
    public var lastNoteAt: Date?
    public var places: [PlaceSummary]
    /// Recent event ids the phone has already applied; the watch only projects the rest.
    public var knownEventIDs: [String]
    /// Start of the running holiday. Optional so snapshots from older versions still decode.
    public var vacationSince: Date?
    /// The phone's dictation reminder settings, so the watch's own reminders follow them
    /// (nil from older phones: no reminders).
    public var prompts: PromptSettings?

    public init(generatedAt: Date, dayStart: Date, weekStart: Date, current: Segment?,
                resumeKind: SegmentKind? = nil, resumePlaceID: String? = nil, tripActive: Bool,
                todayCompleted: TimeInterval, weekCompleted: TimeInterval, lastNoteAt: Date?,
                places: [PlaceSummary], knownEventIDs: [String], vacationSince: Date? = nil,
                prompts: PromptSettings? = nil) {
        self.generatedAt = generatedAt
        self.dayStart = dayStart
        self.weekStart = weekStart
        self.current = current
        self.resumeKind = resumeKind
        self.resumePlaceID = resumePlaceID
        self.tripActive = tripActive
        self.todayCompleted = todayCompleted
        self.weekCompleted = weekCompleted
        self.lastNoteAt = lastNoteAt
        self.places = places
        self.knownEventIDs = knownEventIDs
        self.vacationSince = vacationSince
        self.prompts = prompts
    }

    /// Built on the phone from its full timeline.
    public static func make(timeline: Timeline, events: [JournalEvent], places: [Place], notes: [Note],
                            calendar: WaybookCalendar, now: Date, vacation: Vacation? = nil,
                            prompts: PromptSettings? = nil) -> WatchSnapshot {
        let day = calendar.dayInterval(containing: now)
        let week = calendar.weekInterval(containing: now)
        let running = timeline.running
        var completed = timeline
        completed.segments.removeAll { $0.isRunning }

        // The running break's resume target comes from the segment before it.
        var resumeKind: SegmentKind?
        var resumePlaceID: String?
        if let running, running.kind == .break,
           let prev = timeline.segments.last(where: { !$0.isRunning && $0.end == running.start && $0.kind.isActive }) {
            resumeKind = prev.kind
            resumePlaceID = prev.placeID
        }

        let recent = now.addingTimeInterval(-3 * 24 * 3600)
        return WatchSnapshot(
            generatedAt: now, dayStart: day.start, weekStart: week.start, current: running,
            resumeKind: resumeKind, resumePlaceID: resumePlaceID,
            tripActive: timeline.runningTrip != nil,
            todayCompleted: completed.totals(in: day, now: now).active,
            weekCompleted: completed.totals(in: week, now: now).active,
            lastNoteAt: notes.map(\.date).max(),
            places: places.map { PlaceSummary(id: $0.id, name: $0.name, kind: $0.kind) },
            knownEventIDs: events.filter { $0.date >= recent }.map(\.id),
            vacationSince: vacation?.start, prompts: prompts)
    }
}

/// What the watch (and its widgets) display.
public struct WatchStatus: Codable, Equatable, Sendable {
    public var asOf: Date
    public var dayStart: Date
    public var weekStart: Date
    public var current: Segment?
    public var resumeKind: SegmentKind?
    public var resumePlaceID: String?
    public var tripActive: Bool
    public var todayCompleted: TimeInterval
    public var weekCompleted: TimeInterval
    public var lastNoteAt: Date?
    public var places: [PlaceSummary]
    /// True when the watch has events the phone hasn't confirmed yet.
    public var hasUnsyncedEvents: Bool
    /// Start of the running holiday.
    public var vacationSince: Date?

    public init(asOf: Date, dayStart: Date, weekStart: Date, current: Segment?, resumeKind: SegmentKind?,
                resumePlaceID: String?, tripActive: Bool, todayCompleted: TimeInterval,
                weekCompleted: TimeInterval, lastNoteAt: Date?, places: [PlaceSummary], hasUnsyncedEvents: Bool,
                vacationSince: Date? = nil) {
        self.asOf = asOf
        self.dayStart = dayStart
        self.weekStart = weekStart
        self.current = current
        self.resumeKind = resumeKind
        self.resumePlaceID = resumePlaceID
        self.tripActive = tripActive
        self.todayCompleted = todayCompleted
        self.weekCompleted = weekCompleted
        self.lastNoteAt = lastNoteAt
        self.places = places
        self.hasUnsyncedEvents = hasUnsyncedEvents
        self.vacationSince = vacationSince
    }

    public var isWorking: Bool { current?.kind.isActive ?? false }

    public var isOnBreak: Bool { current?.kind == .break }

    public var isOnVacation: Bool { vacationSince != nil }

    /// Running seconds of the current segment that count for today.
    private func runningActive(in start: Date, now: Date) -> TimeInterval {
        guard let current, current.kind.isActive else { return 0 }
        return max(0, now.timeIntervalSince(max(current.start, start)))
    }

    public func today(at now: Date) -> TimeInterval { todayCompleted + runningActive(in: dayStart, now: now) }

    public func week(at now: Date) -> TimeInterval { weekCompleted + runningActive(in: weekStart, now: now) }

    /// A date such that a counting-up timer started there shows today's total; lets widgets
    /// tick without timeline reloads.
    public var todayTimerReference: Date? {
        guard let current, current.kind.isActive else { return nil }
        return max(current.start, dayStart).addingTimeInterval(-todayCompleted)
    }

    public func placeName(_ id: String?) -> String? {
        guard let id else { return nil }
        return places.first { $0.id == id }?.name
    }

    /// Nothing known yet (fresh install, phone never seen).
    public static func empty(calendar: WaybookCalendar, now: Date) -> WatchStatus {
        WatchStatus(asOf: now, dayStart: calendar.dayInterval(containing: now).start,
                    weekStart: calendar.weekInterval(containing: now).start, current: nil, resumeKind: nil,
                    resumePlaceID: nil, tripActive: false, todayCompleted: 0, weekCompleted: 0,
                    lastNoteAt: nil, places: [], hasUnsyncedEvents: false)
    }
}

/// Lays the watch's own, not yet confirmed events over the phone's last snapshot. This is
/// what keeps the watch useful on the day the phone stays at home.
public enum StatusProjector {
    public static func project(snapshot: WatchSnapshot?, localEvents: [JournalEvent],
                               calendar: WaybookCalendar, now: Date) -> WatchStatus {
        let day = calendar.dayInterval(containing: now)
        let week = calendar.weekInterval(containing: now)
        let known = Set(snapshot?.knownEventIDs ?? [])
        let horizon = snapshot.map { $0.generatedAt.addingTimeInterval(-3 * 24 * 3600) } ?? week.start
        let pending = localEvents.filter { !known.contains($0.id) && $0.date >= horizon }.chronological()

        let placeList = snapshot?.places.map {
            Place(id: $0.id, name: $0.name, kind: $0.kind, latitude: 0, longitude: 0)
        } ?? []
        var machine = TimelineMachine(builder: TimelineBuilder(places: placeList, calendar: calendar))
        machine.open = snapshot?.current
        if let kind = snapshot?.resumeKind {
            machine.resume = ResumeTarget(kind: kind, placeID: snapshot?.resumePlaceID)
        }
        if snapshot?.tripActive == true {
            machine.trip = Trip(id: "t-snapshot", start: snapshot?.generatedAt ?? now, end: nil, state: .confirmed)
        }
        var vacationSince = snapshot?.vacationSince
        for event in pending {
            machine.apply(event)
            if event.kind == .vacationStart, vacationSince == nil { vacationSince = event.date }
            if event.kind == .vacationEnd { vacationSince = nil }
        }
        machine.finish(now: now)

        // Completed time: the snapshot's (if it is about the same day/week) plus whatever the
        // pending events closed since.
        var today = snapshot.map { $0.dayStart == day.start ? $0.todayCompleted : 0 } ?? 0
        var thisWeek = snapshot.map { $0.weekStart == week.start ? $0.weekCompleted : 0 } ?? 0
        for seg in machine.closed where seg.kind.isActive {
            today += seg.overlap(with: day, now: now)
            thisWeek += seg.overlap(with: week, now: now)
        }

        let lastNote = ([snapshot?.lastNoteAt] + pending.filter { $0.kind == .note }.map { Optional($0.date) })
            .compactMap { $0 }.max()

        return WatchStatus(asOf: now, dayStart: day.start, weekStart: week.start, current: machine.open,
                           resumeKind: machine.resume?.kind, resumePlaceID: machine.resume?.placeID,
                           tripActive: machine.trip != nil, todayCompleted: today, weekCompleted: thisWeek,
                           lastNoteAt: lastNote, places: snapshot?.places ?? [], hasUnsyncedEvents: !pending.isEmpty,
                           vacationSince: vacationSince)
    }
}
