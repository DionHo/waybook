import CoreLocation
import Foundation
import SwiftUI
import WaybookKit

/// The phone's single source of truth. Every change goes: raw event or edit → store →
/// rebuild → publish → watch snapshot, prompts, geofences.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let store: Store
    let calendar: WaybookCalendar
    /// Simulator demo mode (launch argument -WaybookDemo): sample week, frozen clock.
    let isDemo: Bool
    private let demoNow: Date?
    private let defaults: UserDefaults

    @Published private(set) var derived = DerivedTimeline()
    @Published private(set) var timeline = Timeline(segments: [], trips: [])
    @Published private(set) var places: [Place] = []
    @Published private(set) var notes: [Note] = []
    /// Spots that look like places worth naming (Inbox "New place").
    @Published private(set) var spots: [Spot] = []
    /// Private holidays (SPEC 9), with the user's edits.
    @Published private(set) var vacations: [Vacation] = []
    // Set from AppModel+Employer.swift, hence not private(set).
    /// policy.yaml (from the backup folder, kept locally) and what was wrong with it.
    @Published var policies = PolicySet()
    @Published var policyIssues: [LogIssue] = []
    /// Absences and employer-version decisions.
    @Published var dayData = DayData()
    /// The employer version from the balance start (or eight weeks back) through today.
    @Published var employer: EmployerResult?
    @Published var employerDays: [DayKey: EmployerDay] = [:]
    /// Meeting time from the calendars' descriptions; padding breaks wrap around it.
    var meetings: [DateInterval] = []
    @Published var settings: AppSettings {
        didSet { if settings != oldValue { settings.save(to: defaults) } }
    }
    /// Shown as an alert by the root view.
    @Published var message: String?
    /// Set by a notification action or the watch; the root view presents dictation.
    @Published var showDictation = false

    let location = LocationService()
    let watchLink = PhoneWatchLink()
    let prompts = PromptScheduler()
    let transcriber = Transcriber()
    let backup = BackupService()
    let motion = MotionService()
    let liveActivity = LiveActivityController()
    let reports = ReportService()
    let presentations = PresentationService()
    let calendars = CalendarService()
    let holidays = HolidayCalendar()
    private let legCache = LegCache()
    /// Railway, station, airport and town data from the bundle (loaded off the main thread).
    private(set) var geodata: Geodata = .none
    private var lastLocationRebuild = Date.distantPast
    /// The newest known position, for the away check (SPEC 9.2).
    var lastPoint: TrackPoint?

    var now: Date { demoNow ?? Date() }

    private init() {
        let args = ProcessInfo.processInfo.arguments
        isDemo = args.contains("-WaybookDemo")
        calendar = WaybookCalendar()
        defaults = isDemo ? (UserDefaults(suiteName: "demo") ?? .standard) : .standard
        settings = AppSettings.load(from: defaults)
        let fm = FileManager.default
        let dir: URL
        if isDemo {
            dir = fm.temporaryDirectory.appendingPathComponent("waybook-demo-\(UUID().uuidString)")
            demoNow = DemoData.now(calendar: calendar)
        } else {
            dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Waybook", isDirectory: true)
            demoNow = nil
        }
        do {
            store = try Store(directory: dir)
        } catch {
            // Without its folder the app can't work at all; fall back to a temporary one so
            // the error is visible instead of a crash.
            store = try! Store(directory: fm.temporaryDirectory.appendingPathComponent("waybook-fallback"))
            message = "Waybook could not open its data folder: \(error.localizedDescription)"
        }
        if isDemo {
            _ = try? store.setPlaces(DemoData.places)
            _ = try? store.append(DemoData.events(calendar: calendar))
            for note in DemoData.notes(calendar: calendar) { _ = try? store.upsert(note: note) }
            let demoLocation = DemoData.location(calendar: calendar)
            _ = try? store.appendTrack(demoLocation.points)
            for visit in demoLocation.visits { _ = try? store.appendVisit(visit) }
            _ = try? store.updateDayData { $0 = DemoData.dayData() }
            geodata = Geodata.load(from: Bundle.main.resourceURL!)
        }
        loadLocalPolicy()
        rebuild()
    }

    /// Called once at launch (also when iOS relaunches the app for a geofence event).
    func start() {
        location.onRegionEvent = { [weak self] placeID, entered, date in
            self?.record(entered ? .enterPlace : .exitPlace, placeID: placeID, at: date, promptOnWorkEnd: true)
        }
        location.onLocations = { [weak self] locations in self?.receive(locations: locations) }
        location.onVisit = { [weak self] v in
            // A visit reported without its arrival (distantPast) can't be placed in time.
            guard v.arrivalDate != .distantPast else { return }
            self?.receive(visit: Visit(arrival: v.arrivalDate,
                                       departure: v.departureDate == .distantFuture ? nil : v.departureDate,
                                       lat: v.coordinate.latitude, lon: v.coordinate.longitude, acc: v.horizontalAccuracy))
        }
        location.monitor(places: places)
        location.startBackgroundMonitoring()
        if timeline.runningTrip != nil { location.setTripTracking(true) }
        updateVacationTracking()
        watchLink.model = self
        watchLink.activate()
        prompts.model = self
        prompts.register()
        prompts.scheduleMonthlyReport()
        transcriber.model = self
        transcriber.processPending()
        _ = try? store.pruneAudio(confirmedBefore: now.addingTimeInterval(-30 * 24 * 3600))
        Task.detached(priority: .utility) {
            let data = Geodata.load(from: Bundle.main.resourceURL!)
            await MainActor.run {
                self.geodata = data
                self.rebuild()
            }
        }
    }

    // MARK: - Timeline

    func rebuild() {
        places = store.places
        notes = store.notes
        vacations = Vacations.derive(store.events, data: store.vacationData)
        let store = self.store
        derived = TimelineBuilder(places: places, calendar: calendar, geodata: geodata)
            .build(store.events, now: now, location: { store.location(in: $0) }, cache: legCache)
        timeline = Timeline(derived: derived, overrides: store.overrides)
        if presumeLunchBreaks() {
            timeline = Timeline(derived: derived, overrides: store.overrides)
        }
        // Hotels and restaurants of a holiday are no places worth naming.
        spots = SpotFinder.spots(visits: vacations.outside(store.visits), places: places, dismissed: store.dismissedSpots,
                                 geodata: geodata, now: now)
        refreshEmployer()
        publish()
    }

    /// Pushes the new state to the watch and reschedules the 3 h prompt.
    private func publish() {
        guard !isDemo else { return }
        watchLink.send(snapshot: WatchSnapshot.make(timeline: timeline, events: store.events, places: places,
                                                    notes: notes, calendar: calendar, now: now, vacation: vacations.running,
                                                    prompts: settings.prompts))
        prompts.rescheduleNoteGap()
        prompts.rescheduleHomeOffice()
        let running = timeline.running
        liveActivity.update(running: settings.liveActivity ? running : nil, title: running.map(title(for:)) ?? "",
                            todayReference: todayTimerReference)
    }

    /// A timer started here counts up to today's working time (nil when not working).
    private var todayTimerReference: Date? {
        guard let running = timeline.running, running.kind.isActive else { return nil }
        let day = calendar.dayInterval(containing: now)
        let completed = timeline.totals(in: day, now: now).active - running.overlap(with: day, now: now)
        return max(running.start, day.start).addingTimeInterval(-completed)
    }

    func title(for seg: Segment) -> String {
        switch seg.kind {
        case .work:
            if seg.isHomeOffice { return String(localized: "Home office") }
            if let place = placeName(seg.placeID) { return String(localized: "Work · \(place)") }
            return String(localized: "Work")
        case .travel:
            if let mode = seg.transport { return String(localized: "Travel · \(mode.localizedName)") }
            return String(localized: "Travel")
        case .break: return String(localized: "Break")
        case .private: return String(localized: "Private")
        }
    }

    /// A user action or detection on this phone.
    func record(_ kind: EventKind, placeID: String? = nil, noteID: String? = nil, at date: Date? = nil,
                refDate: Date? = nil, value: String? = nil, promptOnWorkEnd: Bool = false) {
        let event = JournalEvent(date: date ?? now, kind: kind, device: .phone, placeID: placeID, noteID: noteID,
                                 refDate: refDate, value: value)
        receive([event], promptOnWorkEnd: promptOnWorkEnd)
    }

    /// Events from this phone or from the watch.
    func receive(_ events: [JournalEvent], promptOnWorkEnd: Bool = false) {
        let before = timeline.running
        let fresh: [JournalEvent]
        do {
            fresh = try store.append(events)
            guard !fresh.isEmpty else { return }
        } catch {
            message = "Could not save: \(error.localizedDescription)"
            return
        }
        // Stop and Pause always end what the user sees, also an open correction that no
        // derived segment would close (the stuck afternoon of 2026-12-17).
        for event in fresh where event.isManual && (event.kind == .stop || event.kind == .pause) {
            try? store.updateOverrides { _ = $0.endRunning(at: event.date) }
        }
        rebuild()
        if promptOnWorkEnd, let before, before.kind.isActive, timeline.running?.kind.isActive != true,
           let ended = timeline.segments.first(where: { $0.start == before.start && $0.end != nil }) {
            prompts.workEnded(at: ended.end!, placeName: placeName(ended.placeID))
        }
        for event in fresh { react(to: event, runningBefore: before) }
    }

    /// Follow-ups of single events: trip tracking on and off, home-office reminders.
    private func react(to event: JournalEvent, runningBefore: Segment?) {
        switch event.kind {
        case .startTrip:
            location.setTripTracking(true)
        case .endTrip:
            finishTrip()
        case .enterPlace:
            // Back home or at a work site: a detected trip is over.
            if let trip = timeline.runningTrip, trip.state == .detected,
               let place = places.first(where: { $0.id == event.placeID }), place.kind == .home || place.kind == .workSite {
                record(.tripDetectedEnd, at: event.date)
                finishTrip()
            }
        case .vacationStart:
            // Pressed when already on the way: the trip detected meanwhile was no business trip.
            if abs(event.date.timeIntervalSince(now)) < 30 * 60 { dropDetectedTrip(at: event.date) }
            updateVacationTracking()
        case .vacationEnd:
            updateVacationTracking()
        case .exitPlace:
            if event.placeID == Place.homeID, let running = timeline.running,
               running.isHomeOffice || (running.kind == .break && running.placeID == Place.homeID) {
                prompts.homeOfficeLeft(at: event.date, since: running.start)
            }
        default:
            break
        }
    }

    // MARK: - Location

    func receive(locations: [CLLocation]) {
        let points = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 200 }.map {
            TrackPoint(t: $0.timestamp, lat: $0.coordinate.latitude, lon: $0.coordinate.longitude,
                       acc: $0.horizontalAccuracy, speed: $0.speed >= 0 ? $0.speed : nil, device: .phone)
        }
        guard !points.isEmpty else { return }
        try? store.appendTrack(points)
        if let last = points.last {
            lastPoint = last
            updateVacationTracking()
            detectTripStart(at: last)
        }
        // During a trip the legs grow with the track; refresh now and then, not per fix.
        if timeline.runningTrip != nil, now.timeIntervalSince(lastLocationRebuild) > 120 {
            lastLocationRebuild = now
            rebuild()
        }
    }

    /// The watch's track from a time without the phone: stored, and trips in it are added
    /// afterwards (detected) where none is recorded yet.
    func receive(watchTrack points: [TrackPoint]) {
        try? store.appendTrack(points)
        let anchors = places.filter { $0.kind == .home || $0.kind == .workSite }
        for interval in TripDetector.trips(in: points, anchors: anchors, minDistance: settings.tripMinDistanceKm * 1000) {
            let overlaps = timeline.trips.contains { $0.start < interval.end && ($0.end ?? now) > interval.start }
                || vacations.overlaps(interval)
            guard settings.tripDetection, !overlaps else { continue }
            record(.tripDetectedStart, at: interval.start)
            record(.tripDetectedEnd, at: interval.end)
        }
        rebuild()
    }

    func receive(visit: Visit) {
        try? store.appendVisit(visit)
        let t = visit.departure.flatMap { $0 < .distantFuture ? $0 : nil } ?? visit.arrival
        if t > (lastPoint?.t ?? .distantPast) {
            lastPoint = TrackPoint(t: t, lat: visit.lat, lon: visit.lon, acc: visit.acc, device: .phone)
            updateVacationTracking()
        }
        if timeline.runningTrip != nil {
            // Arrived somewhere on the way: the leg before is finished, ask about it.
            refreshMotionAndAsk()
        } else {
            rebuild()
        }
    }

    /// Far enough from home and every work site, with no trip running: a business trip
    /// started when the last of those places was left.
    private func detectTripStart(at point: TrackPoint) {
        // Not on a holiday or an absence day: a trip then is private.
        guard settings.tripDetection, timeline.runningTrip == nil, vacations.running == nil,
              dayData.absence(calendar.dayKey(point.t)) == nil else { return }
        let anchors = places.filter { $0.kind == .home || $0.kind == .workSite }
        guard !anchors.isEmpty else { return }
        let nearest = anchors.map { Geo.distance(point, $0) }.min() ?? 0
        guard nearest > settings.tripMinDistanceKm * 1000 else { return }
        let anchorIDs = Set(anchors.map(\.id))
        let departure = store.events.chronological().last {
            $0.kind == .exitPlace && anchorIDs.contains($0.placeID ?? "") && $0.date > point.t.addingTimeInterval(-12 * 3600)
        }?.date ?? point.t
        record(.tripDetectedStart, at: departure)
        location.setTripTracking(true)
    }

    private func finishTrip() {
        location.setTripTracking(false)
        refreshMotionAndAsk()
    }

    /// Copies Core Motion's samples for the current or last trip into the store (they are
    /// gone after 7 days), rebuilds and asks about car legs.
    private func refreshMotionAndAsk() {
        guard let trip = timeline.trips.last else {
            rebuild()
            return
        }
        let start = trip.start, end = trip.end ?? now
        Task {
            let samples = await motion.samples(from: start, to: end)
            if !samples.isEmpty { try? store.appendMotion(samples) }
            rebuild()
            prompts.askDriverQuestions()
        }
    }

    func answerDriver(for segment: Segment, drove: Bool) {
        let mid = segment.start.addingTimeInterval(segment.duration(now: now) / 2)
        record(.driverAnswer, refDate: mid, value: drove ? "driver" : "passenger")
    }

    /// Finished car legs nobody said "I drove" / "passenger" for yet.
    var carLegsToAnswer: [Segment] {
        timeline.segments.filter {
            $0.kind == .travel && $0.transport == .car && $0.drove == nil && !$0.isRunning
                && $0.start > now.addingTimeInterval(-30 * 24 * 3600)
        }
    }

    /// Detected trips that ended and wait for "Confirm".
    var tripsToConfirm: [Trip] {
        timeline.trips.filter { $0.state == .detected && $0.end != nil }.reversed()
    }

    func confirm(trip: Trip) {
        let interval = DateInterval(start: trip.start, end: trip.end ?? now)
        apply([.confirmTrip(trip.id), .confirm(timeline.openItems(in: interval, now: now).map(\.id))])
    }

    func dismiss(spot: Spot, forever: Bool) {
        var list = store.dismissedSpots
        list.append(DismissedSpot(lat: spot.lat, lon: spot.lon, until: forever ? nil : now.addingTimeInterval(7 * 24 * 3600)))
        try? store.setDismissedSpots(list)
        rebuild()
    }

    /// Where a trip went: the place or town of its longest stay.
    func destination(of trip: Trip) -> String? {
        let interval = DateInterval(start: trip.start, end: trip.end ?? now)
        guard let stay = timeline.segments(overlapping: interval, now: now)
            .filter({ $0.kind == .work })
            .max(by: { $0.duration(now: now) < $1.duration(now: now) }) else { return nil }
        if let name = placeName(stay.placeID) { return name }
        let pts = store.track(from: stay.start, to: stay.end(or: now))
        guard !pts.isEmpty else { return nil }
        let lat = pts.map(\.lat).reduce(0, +) / Double(pts.count)
        let lon = pts.map(\.lon).reduce(0, +) / Double(pts.count)
        return geodata.townName(lat: lat, lon: lon).map { String(localized: "near \($0)") }
    }

    /// Path length of a segment's track, in metres.
    func distance(of segment: Segment) -> Double {
        let pts = store.track(from: segment.start, to: segment.end(or: now))
        return zip(pts, pts.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }
    }

    func track(on day: DayKey) -> [TrackPoint] {
        let interval = calendar.dayInterval(day)
        return store.track(from: interval.start, to: min(interval.end, now))
    }

    func apply(_ edits: [TimelineEdit]) {
        let (result, failures) = store.overrides.applying(edits, derived: derived, now: now)
        do {
            try store.updateOverrides { $0 = result }
        } catch {
            message = "Could not save: \(error.localizedDescription)"
        }
        if let failure = failures.first {
            message = describe(failure.1)
        }
        rebuild()
    }

    func confirmWeek(containing date: Date) {
        let week = calendar.weekInterval(containing: date)
        apply(timeline.confirmEdits(in: week, now: now))
        for note in notes where week.contains(note.date) && note.transcriptState == .done && !note.confirmed {
            var n = note
            n.confirmed = true
            try? store.upsert(note: n)
        }
        rebuild()
    }

    private func describe(_ error: Error) -> String {
        switch error as? TimelineEditError {
        case .segmentIsRunning: return String(localized: "A running entry can't be changed. Stop it first.")
        case .splitOutsideSegment: return String(localized: "That time is outside the entry.")
        case .nothingToMerge: return String(localized: "There is no next entry to merge with.")
        case .unknownSegment: return String(localized: "That entry no longer exists.")
        case nil: return error.localizedDescription
        }
    }

    // MARK: - Queries for views

    func placeName(_ id: String?) -> String? {
        guard let id else { return nil }
        return places.first { $0.id == id }?.name
    }

    var workplaces: [Place] { places.filter { $0.kind.isWorkplace } }

    func totals(on day: DayKey) -> Totals {
        timeline.totals(in: calendar.dayInterval(day), now: now)
    }

    func segments(on day: DayKey) -> [Segment] {
        timeline.segments(overlapping: calendar.dayInterval(day), now: now)
    }

    func notes(on day: DayKey) -> [Note] {
        let interval = calendar.dayInterval(day)
        return notes.filter { interval.contains($0.date) }
    }

    var today: DayKey { calendar.dayKey(now) }

    /// Everything that waits for the user: trips, driver questions, new places, days with
    /// detected entries, notes that failed, employer-version decisions, the monthly report.
    var inboxCount: Int {
        tripsToConfirm.count + carLegsToAnswer.count + spots.count + openDays.count
            + notes.filter { $0.transcriptState == .failed }.count
            + weekendDecisions.count + drawDownProposals.count + unaccountedDays.count + (reportDue == nil ? 0 : 1)
    }

    var openDays: [DayKey] {
        let todayStart = calendar.startOfDay(today)
        var days = Set<DayKey>()
        for seg in timeline.segments where seg.state == .detected && !seg.isRunning && seg.start < todayStart {
            days.insert(calendar.dayKey(seg.start))
        }
        return days.sorted(by: >)
    }

    // MARK: - Places

    func save(place: Place) {
        var list = places.filter { $0.id != place.id }
        list.append(place)
        list.sort { ($0.kind.sortOrder, $0.name) < ($1.kind.sortOrder, $1.name) }
        setPlaces(list)
    }

    func delete(place: Place) {
        setPlaces(places.filter { $0.id != place.id })
    }

    private func setPlaces(_ list: [Place]) {
        do {
            try store.setPlaces(list)
        } catch {
            message = "Could not save places: \(error.localizedDescription)"
        }
        location.monitor(places: list)
        rebuild()
    }

    // MARK: - Notes

    /// A finished dictation from this phone (the file is already in the audio folder).
    func addDictation(id: String, startedAt: Date, language: String, duration: TimeInterval, fileName: String) {
        let note = Note(id: id, date: startedAt, language: language, device: .phone, audioFile: fileName,
                        duration: duration, transcriptState: .pending)
        save(note: note)
        record(.note, noteID: id, at: startedAt)
        transcriber.processPending()
    }

    /// A dictation recorded on the watch; its audio file was moved into place by the link.
    func receiveWatchNote(_ note: Note) {
        var n = note
        n.transcriptState = .pending
        save(note: n)
        transcriber.processPending()
    }

    /// Dictated with the watch's own text input: finished text, kept as it came.
    func receiveWatchTextNotes(_ incoming: [Note]) {
        for note in incoming {
            try? store.upsert(note: note)
        }
        notes = store.notes
        publish()
    }

    func save(note: Note) {
        do {
            try store.upsert(note: note)
        } catch {
            message = "Could not save the note: \(error.localizedDescription)"
        }
        notes = store.notes
        publish()
    }

    func delete(note: Note) {
        try? store.deleteNote(id: note.id)
        notes = store.notes
    }

    func audioURL(for note: Note) -> URL? {
        note.audioFile.map { store.audioDirectory.appendingPathComponent($0) }
    }

    // MARK: - Import

    func importPlan(for text: String) -> (ImportPlan, [LogIssue]) {
        let (log, issues) = WorkLogParser(fallbackTimeZone: calendar.timeZone).parse(text)
        var plan = WorkLogImporter.plan(log, timeline: timeline, overrides: store.overrides, notes: notes,
                                        places: places, now: now)
        plan.issues = issues + plan.issues
        return (plan, plan.issues)
    }

    func apply(plan: ImportPlan, takeFileFor conflictIDs: Set<String>) {
        var edits = plan.edits
        for c in plan.conflicts where conflictIDs.contains(c.id) {
            edits.append(.update(c.file))
        }
        for note in plan.notes { try? store.upsert(note: note) }
        if !plan.places.isEmpty {
            var list = places
            for p in plan.places {
                list.removeAll { $0.id == p.id }
                list.append(p)
            }
            setPlaces(list)
        }
        apply(edits)
    }

    // MARK: - Settings

    func eraseAll() {
        try? store.eraseAll()
        try? FileManager.default.removeItem(at: policyURL)
        loadLocalPolicy()
        settings = AppSettings()
        location.monitor(places: [])
        rebuild()
    }
}
