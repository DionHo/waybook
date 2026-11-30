import Foundation

/// File-based storage, one folder per device:
///
///     events.jsonl     raw events, append-only, one JSON object per line
///     overrides.json   the user's corrections
///     places.json
///     notes.json
///     audio/           dictation recordings
///     tracks/          GPS fixes, one JSON Lines file per UTC day
///     motion/          Core Motion samples of trips, one file per UTC day
///     visits.jsonl     CLVisit arrivals/departures
///     spots.json       spots the user dismissed
///     days.json        absences and employer-version decisions per day
///     vacations.json   the user's changes to holidays and their presentation settings
///
/// Plain files keep the data readable, easy to back up to the Synology folder, and testable
/// on Linux. Everything is held in memory; the volumes are small (a few dozen events a day).
public final class Store: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()
    private var _events: [JournalEvent] = []
    private var eventIDs: Set<String> = []
    private var _overrides = Overrides()
    private var _places: [Place] = []
    private var _notes: [Note] = []
    private var trackCache: [String: [TrackPoint]] = [:]
    private var motionCache: [String: [MotionSample]] = [:]
    private var _visits: [Visit]?
    private var _dayData = DayData()
    private var _vacationData = VacationData()

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        try load()
    }

    public var audioDirectory: URL { directory.appendingPathComponent("audio", isDirectory: true) }
    private var eventsURL: URL { directory.appendingPathComponent("events.jsonl") }
    private var overridesURL: URL { directory.appendingPathComponent("overrides.json") }
    private var placesURL: URL { directory.appendingPathComponent("places.json") }
    private var notesURL: URL { directory.appendingPathComponent("notes.json") }

    private var tracksDir: URL { directory.appendingPathComponent("tracks", isDirectory: true) }
    private var motionDir: URL { directory.appendingPathComponent("motion", isDirectory: true) }
    private var visitsURL: URL { directory.appendingPathComponent("visits.jsonl") }
    private var spotsURL: URL { directory.appendingPathComponent("spots.json") }
    private var daysURL: URL { directory.appendingPathComponent("days.json") }
    private var vacationsURL: URL { directory.appendingPathComponent("vacations.json") }

    /// Files a backup should copy (audio, tracks and motion are folders, copied separately).
    public var dataFiles: [URL] { [eventsURL, overridesURL, placesURL, notesURL, visitsURL, spotsURL, daysURL, vacationsURL] }
    public var dataFolders: [URL] { [tracksDir, motionDir] }

    // MARK: reading

    public var events: [JournalEvent] { lock.locked { _events } }
    public var overrides: Overrides { lock.locked { _overrides } }
    public var places: [Place] { lock.locked { _places } }
    public var notes: [Note] { lock.locked { _notes } }
    public var dayData: DayData { lock.locked { _dayData } }
    public var vacationData: VacationData { lock.locked { _vacationData } }

    public func contains(eventID: String) -> Bool { lock.locked { eventIDs.contains(eventID) } }

    // MARK: writing

    /// Appends events not stored yet; returns those that were new.
    @discardableResult
    public func append(_ events: [JournalEvent]) throws -> [JournalEvent] {
        try lock.locked {
            var fresh: [JournalEvent] = []
            for e in events where !eventIDs.contains(e.id) {
                eventIDs.insert(e.id)
                fresh.append(e)
            }
            guard !fresh.isEmpty else { return [] }
            var data = Data()
            for e in fresh {
                data.append(try Store.encoder.encode(e))
                data.append(0x0A)
            }
            if FileManager.default.fileExists(atPath: eventsURL.path) {
                let handle = try FileHandle(forWritingTo: eventsURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: eventsURL, options: .atomic)
            }
            _events.append(contentsOf: fresh)
            return fresh
        }
    }

    public func updateOverrides(_ change: (inout Overrides) throws -> Void) throws {
        try lock.locked {
            var copy = _overrides
            try change(&copy)
            try write(copy, to: overridesURL)
            _overrides = copy
        }
    }

    public func updateDayData(_ change: (inout DayData) throws -> Void) throws {
        try lock.locked {
            var copy = _dayData
            try change(&copy)
            try write(copy, to: daysURL)
            _dayData = copy
        }
    }

    public func updateVacationData(_ change: (inout VacationData) throws -> Void) throws {
        try lock.locked {
            var copy = _vacationData
            try change(&copy)
            try write(copy, to: vacationsURL)
            _vacationData = copy
        }
    }

    public func setPlaces(_ places: [Place]) throws {
        try lock.locked {
            try write(places, to: placesURL)
            _places = places
        }
    }

    public func upsert(note: Note) throws {
        try lock.locked {
            var copy = _notes
            if let i = copy.firstIndex(where: { $0.id == note.id }) {
                copy[i] = note
            } else {
                copy.append(note)
                copy.sort { $0.date < $1.date }
            }
            try write(copy, to: notesURL)
            _notes = copy
        }
    }

    public func deleteNote(id: String) throws {
        try lock.locked {
            guard let note = _notes.first(where: { $0.id == id }) else { return }
            if let file = note.audioFile {
                try? FileManager.default.removeItem(at: audioDirectory.appendingPathComponent(file))
            }
            let copy = _notes.filter { $0.id != id }
            try write(copy, to: notesURL)
            _notes = copy
        }
    }

    // MARK: location

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func days(from: Date, to: Date) -> [String] {
        var out: [String] = []
        var d = from
        while d <= to.addingTimeInterval(86_400) {
            let name = dayFormat.string(from: d)
            if out.last != name { out.append(name) }
            d = d.addingTimeInterval(86_400)
        }
        return out
    }

    /// The day files in `folder` that can hold entries from `from` to `to`. Short spans are
    /// named day by day; longer ones come from the folder listing, so an open start
    /// (`.distantPast`, the watch's first track transfer) costs no more than a week. Walking
    /// from year 1 day by day took the watch half a minute and most of its memory.
    private func dayNames(in folder: URL, from: Date, to: Date) -> [String] {
        guard to.timeIntervalSince(from) > 62 * 86_400 else { return Store.days(from: from, to: to) }
        let first = Store.dayFormat.string(from: from)
        let last = Store.dayFormat.string(from: to.addingTimeInterval(86_400))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.compactMap { name -> String? in
            guard name.hasSuffix(".jsonl") else { return nil }
            let day = String(name.dropLast(6))
            return day.count == 10 && day >= first && day <= last ? day : nil
        }.sorted()
    }

    public func appendTrack(_ points: [TrackPoint]) throws {
        try lock.locked {
            let groups = Dictionary(grouping: points) { Store.dayFormat.string(from: $0.t) }
            for (day, pts) in groups {
                try appendLines(pts, to: tracksDir.appendingPathComponent(day + ".jsonl"))
                trackCache[day] = nil
            }
        }
    }

    public func track(from: Date, to: Date) -> [TrackPoint] {
        lock.locked {
            var out: [TrackPoint] = []
            for day in dayNames(in: tracksDir, from: from, to: to) {
                if trackCache[day] == nil {
                    trackCache[day] = readLines(tracksDir.appendingPathComponent(day + ".jsonl"))
                }
                out += trackCache[day]!.filter { $0.t >= from && $0.t <= to }
            }
            var seen = Set<Date>()
            return out.sorted { $0.t < $1.t }.filter { seen.insert($0.t).inserted }
        }
    }

    public func appendMotion(_ samples: [MotionSample]) throws {
        try lock.locked {
            let groups = Dictionary(grouping: samples) { Store.dayFormat.string(from: $0.start) }
            for (day, list) in groups {
                try appendLines(list, to: motionDir.appendingPathComponent(day + ".jsonl"))
                motionCache[day] = nil
            }
        }
    }

    public func motion(from: Date, to: Date) -> [MotionSample] {
        lock.locked {
            var out: [MotionSample] = []
            for day in dayNames(in: motionDir, from: from.addingTimeInterval(-86_400), to: to) {
                if motionCache[day] == nil {
                    motionCache[day] = readLines(motionDir.appendingPathComponent(day + ".jsonl"))
                }
                out += motionCache[day]!.filter { $0.end > from && $0.start < to }
            }
            var seen = Set<Date>()
            return out.sorted { $0.start < $1.start }.filter { seen.insert($0.start).inserted }
        }
    }

    /// iOS reports a visit at arrival and again at departure; the later report wins.
    public func appendVisit(_ visit: Visit) throws {
        try lock.locked {
            try appendLines([visit], to: visitsURL)
            _visits = nil
        }
    }

    public var visits: [Visit] {
        lock.locked {
            if _visits == nil {
                let raw: [Visit] = readLines(visitsURL)
                var byArrival: [Date: Visit] = [:]
                for v in raw {
                    if let existing = byArrival[v.arrival], existing.departure != nil, v.departure == nil { continue }
                    byArrival[v.arrival] = v
                }
                _visits = byArrival.values.sorted { $0.arrival < $1.arrival }
            }
            return _visits!
        }
    }

    public func location(in interval: DateInterval) -> LocationData {
        LocationData(points: track(from: interval.start, to: interval.end),
                     visits: visits.filter { $0.arrival < interval.end && ($0.departure ?? .distantFuture) > interval.start },
                     motion: motion(from: interval.start, to: interval.end))
    }

    public var dismissedSpots: [DismissedSpot] {
        lock.locked { (try? read(spotsURL)) ?? [] }
    }

    public func setDismissedSpots(_ spots: [DismissedSpot]) throws {
        try lock.locked { try write(spots, to: spotsURL) }
    }

    /// Recordings of notes whose text was confirmed long enough ago are deleted; the text stays.
    @discardableResult
    public func pruneAudio(confirmedBefore cutoff: Date) throws -> Int {
        try lock.locked {
            var copy = _notes
            var removed = 0
            for i in copy.indices where copy[i].confirmed && copy[i].date < cutoff {
                guard let file = copy[i].audioFile else { continue }
                try? FileManager.default.removeItem(at: audioDirectory.appendingPathComponent(file))
                copy[i].audioFile = nil
                removed += 1
            }
            if removed > 0 {
                try write(copy, to: notesURL)
                _notes = copy
            }
            return removed
        }
    }

    private func appendLines<T: Encodable>(_ items: [T], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data()
        for item in items {
            data.append(try Store.encoder.encode(item))
            data.append(0x0A)
        }
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: url, options: .atomic)
        }
    }

    private func readLines<T: Decodable>(_ url: URL) -> [T] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? Store.decoder.decode(T.self, from: Data($0.utf8)) }
    }

    /// Removes everything (Settings › Delete all data).
    public func eraseAll() throws {
        try lock.locked {
            for url in [eventsURL, overridesURL, placesURL, notesURL, visitsURL, spotsURL, daysURL, vacationsURL, tracksDir, motionDir] {
                try? FileManager.default.removeItem(at: url)
            }
            trackCache = [:]
            motionCache = [:]
            _visits = nil
            try? FileManager.default.removeItem(at: audioDirectory)
            try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
            _events = []
            eventIDs = []
            _overrides = Overrides()
            _places = []
            _notes = []
            _dayData = DayData()
            _vacationData = VacationData()
        }
    }

    // MARK: private

    private func load() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: eventsURL.path) {
            let text = try String(contentsOf: eventsURL, encoding: .utf8)
            for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
                // A torn last line (crash mid-write) is skipped rather than failing the store.
                guard let e = try? Store.decoder.decode(JournalEvent.self, from: Data(line.utf8)) else { continue }
                if eventIDs.insert(e.id).inserted { _events.append(e) }
            }
        }
        if let o: Overrides = try read(overridesURL) { _overrides = o }
        if let p: [Place] = try read(placesURL) { _places = p }
        if let n: [Note] = try read(notesURL) { _notes = n }
        if let d: DayData = try? read(daysURL) { _dayData = d }
        if let v: VacationData = try? read(vacationsURL) { _vacationData = v }
    }

    private func read<T: Decodable>(_ url: URL) throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Store.decoder.decode(T.self, from: Data(contentsOf: url))
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try Store.encoder.encode(value).write(to: url, options: .atomic)
    }
}

extension NSLock {
    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
