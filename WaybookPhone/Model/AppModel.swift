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
        }
        rebuild()
    }

    /// Called once at launch (also when iOS relaunches the app for a geofence event).
    func start() {
        location.onRegionEvent = { [weak self] placeID, entered, date in
            self?.record(entered ? .enterPlace : .exitPlace, placeID: placeID, at: date, promptOnWorkEnd: true)
        }
        location.monitor(places: places)
        watchLink.model = self
        watchLink.activate()
        prompts.model = self
        prompts.register()
        transcriber.model = self
        transcriber.processPending()
    }

    // MARK: - Timeline

    func rebuild() {
        places = store.places
        notes = store.notes
        derived = TimelineBuilder(places: places, calendar: calendar).build(store.events, now: now)
        timeline = Timeline(derived: derived, overrides: store.overrides)
        publish()
    }

    /// Pushes the new state to the watch and reschedules the 3 h prompt.
    private func publish() {
        guard !isDemo else { return }
        watchLink.send(snapshot: WatchSnapshot.make(timeline: timeline, events: store.events, places: places,
                                                    notes: notes, calendar: calendar, now: now))
        prompts.rescheduleNoteGap()
    }

    /// A user action or detection on this phone.
    func record(_ kind: EventKind, placeID: String? = nil, noteID: String? = nil, at date: Date? = nil,
                promptOnWorkEnd: Bool = false) {
        let event = JournalEvent(date: date ?? now, kind: kind, device: .phone, placeID: placeID, noteID: noteID)
        receive([event], promptOnWorkEnd: promptOnWorkEnd)
    }

    /// Events from this phone or from the watch.
    func receive(_ events: [JournalEvent], promptOnWorkEnd: Bool = false) {
        let before = timeline.running
        do {
            guard try !store.append(events).isEmpty else { return }
        } catch {
            message = "Could not save: \(error.localizedDescription)"
            return
        }
        rebuild()
        if promptOnWorkEnd, let before, before.kind.isActive, timeline.running?.kind.isActive != true,
           let ended = timeline.segments.first(where: { $0.start == before.start && $0.end != nil }) {
            prompts.workEnded(at: ended.end!, placeName: placeName(ended.placeID))
        }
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

    /// Past days with detected entries, plus notes that need attention.
    var inboxCount: Int {
        openDays.count + notes.filter { $0.transcriptState == .failed }.count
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
        settings = AppSettings()
        location.monitor(places: [])
        rebuild()
    }
}
