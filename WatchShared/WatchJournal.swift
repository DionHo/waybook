import Foundation
import WaybookKit

/// The watch's own records, in the App Group so the widgets can read and add to them:
///
///     watch/events.jsonl, notes.json, audio/   (a WaybookKit Store)
///     watch/snapshot.json                       the phone's last snapshot
///     watch/sent.json                           ids already handed to WatchConnectivity
///
/// Every call opens the files afresh, because the app and the widget extension are separate
/// processes writing to the same journal.
struct WatchJournal {
    static let pendingDictationKey = "pendingDictation"
    static let isDemo = ProcessInfo.processInfo.arguments.contains("-WaybookDemo")

    let directory: URL
    let calendar = WaybookCalendar()
    let isDemo: Bool

    static func standard() -> WatchJournal {
        if isDemo { return demo }
        return WatchJournal(directory: SharedContainer.directory.appendingPathComponent("watch", isDirectory: true), isDemo: false)
    }

    var now: Date { isDemo ? DemoData.now(calendar: calendar) : Date() }

    func store() throws -> Store { try Store(directory: directory) }

    @discardableResult
    func record(_ kind: EventKind, placeID: String? = nil, noteID: String? = nil, at date: Date? = nil) throws -> JournalEvent {
        let event = JournalEvent(date: date ?? now, kind: kind, device: .watch, placeID: placeID, noteID: noteID)
        try store().append([event])
        return event
    }

    func status() -> WatchStatus {
        let events = (try? store().events) ?? []
        return StatusProjector.project(snapshot: snapshot, localEvents: events, calendar: calendar, now: now)
    }

    // MARK: snapshot

    private var snapshotURL: URL { directory.appendingPathComponent("snapshot.json") }

    var snapshot: WatchSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? Self.decoder.decode(WatchSnapshot.self, from: data)
    }

    func save(snapshot: WatchSnapshot) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Self.encoder.encode(snapshot).write(to: snapshotURL, options: .atomic)
    }

    // MARK: sending

    private var sentURL: URL { directory.appendingPathComponent("sent.json") }

    var sentIDs: Set<String> {
        guard let data = try? Data(contentsOf: sentURL),
              let ids = try? JSONDecoder().decode(Set<String>.self, from: data) else { return [] }
        return ids
    }

    func setSent(_ ids: Set<String>) {
        try? JSONEncoder().encode(ids).write(to: sentURL, options: .atomic)
    }

    private var trackSentURL: URL { directory.appendingPathComponent("track-sent.json") }

    /// Time of the newest track point handed to WatchConnectivity.
    var trackSentUntil: Date {
        get {
            guard let data = try? Data(contentsOf: trackSentURL),
                  let t = try? Self.decoder.decode(Date.self, from: data) else { return .distantPast }
            return t
        }
        nonmutating set { try? Self.encoder.encode(newValue).write(to: trackSentURL, options: .atomic) }
    }

    /// Events and notes not yet handed to WatchConnectivity.
    func unsent() -> (events: [JournalEvent], notes: [Note]) {
        guard let s = try? store() else { return ([], []) }
        let sent = sentIDs
        return (s.events.filter { !sent.contains($0.id) }, s.notes.filter { !sent.contains("note-" + $0.id) })
    }

    // MARK: coding

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    // MARK: demo

    /// Simulator screenshots: the walkthrough week as if recorded on the watch.
    static let demo: WatchJournal = {
        let calendar = WaybookCalendar()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("waybook-watch-demo-\(UUID().uuidString)")
        let journal = WatchJournal(directory: dir, isDemo: true)
        if let store = try? journal.store() {
            _ = try? store.append(DemoData.events(calendar: calendar))
            for note in DemoData.notes(calendar: calendar) { try? store.upsert(note: note) }
        }
        let monday = calendar.weekInterval(containing: DemoData.now(calendar: calendar)).start
        journal.save(snapshot: WatchSnapshot(
            generatedAt: monday, dayStart: monday, weekStart: monday, current: nil, tripActive: false,
            todayCompleted: 0, weekCompleted: 0, lastNoteAt: nil,
            places: DemoData.places.map { PlaceSummary(id: $0.id, name: $0.name, kind: $0.kind) },
            knownEventIDs: []))
        journal.setSent(Set(DemoData.events(calendar: calendar).map(\.id)))
        return journal
    }()
}
