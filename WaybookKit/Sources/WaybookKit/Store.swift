import Foundation

/// File-based storage, one folder per device:
///
///     events.jsonl     raw events, append-only, one JSON object per line
///     overrides.json   the user's corrections
///     places.json
///     notes.json
///     audio/           dictation recordings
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

    /// Files a backup should copy (audio is copied separately).
    public var dataFiles: [URL] { [eventsURL, overridesURL, placesURL, notesURL] }

    // MARK: reading

    public var events: [JournalEvent] { lock.locked { _events } }
    public var overrides: Overrides { lock.locked { _overrides } }
    public var places: [Place] { lock.locked { _places } }
    public var notes: [Note] { lock.locked { _notes } }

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

    /// Removes everything (Settings › Delete all data).
    public func eraseAll() throws {
        try lock.locked {
            for url in [eventsURL, overridesURL, placesURL, notesURL] {
                try? FileManager.default.removeItem(at: url)
            }
            try? FileManager.default.removeItem(at: audioDirectory)
            try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
            _events = []
            eventIDs = []
            _overrides = Overrides()
            _places = []
            _notes = []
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
