import Foundation

/// A private holiday (SPEC 9), started and ended by hand on the phone or the watch. Its
/// diary (notes, stops, track) and the presentation are built from what was recorded in
/// between. "Holiday" in the UI; `Vacation` in code so it isn't mixed up with public
/// holidays (`HolidayCalendar`).
public struct Vacation: Identifiable, Hashable, Sendable {
    /// "v" + the id of the event that started it, so edits keyed by id survive rebuilds.
    public var id: String
    /// nil until the user names it.
    public var title: String?
    public var start: Date
    /// nil while it runs.
    public var end: Date?
    public var options: VacationEdit

    public init(id: String, title: String?, start: Date, end: Date?, options: VacationEdit = VacationEdit()) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.options = options
    }

    public var isRunning: Bool { end == nil }

    public func interval(now: Date) -> DateInterval {
        DateInterval(start: start, end: max(start, end ?? now))
    }

    public func contains(_ date: Date) -> Bool {
        date >= start && (end.map { date < $0 } ?? true)
    }

    /// The days it touches, the first and last possibly only in part.
    public func days(calendar: WaybookCalendar, now: Date) -> [DayKey] {
        calendar.days(in: interval(now: now))
    }

    /// "2026-08-norwegen": the folder name of the presentation.
    public func folderName(calendar: WaybookCalendar) -> String {
        let day = calendar.dayKey(start)
        let month = String(format: "%04d-%02d", day.year, day.month)
        let slug = Self.slug(title ?? "")
        return slug.isEmpty ? "\(month)-\(day.day)" : "\(month)-\(slug)"
    }

    /// Lower case, ASCII letters and digits, words joined by "-"; German umlauts spelled out.
    public static func slug(_ text: String) -> String {
        var s = text.lowercased()
        for (a, b) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss"), ("æ", "ae"), ("ø", "oe"), ("å", "aa")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        s = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        var dash = false
        for ch in s.unicodeScalars {
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") {
                if dash && !out.isEmpty { out.append("-") }
                out.unicodeScalars.append(ch)
                dash = false
            } else {
                dash = true
            }
        }
        return String(out.prefix(40))
    }
}

/// The user's changes to a holiday and its presentation settings, kept in vacations.json
/// (the start and end events stay as they were recorded).
public struct VacationEdit: Codable, Equatable, Hashable, Sendable {
    public var title: String?
    public var start: Date?
    public var end: Date?
    public var deleted: Bool
    /// Only photos and videos marked as favourites go into the presentation.
    public var favoritesOnly: Bool
    /// Media left out of the presentation, by their library id.
    public var excludedMedia: [String]
    /// Unused: from the first plan for Synology Photos; kept so stored files still decode.
    public var useNAS: Bool
    /// Folders on the NAS whose photos and videos of the holiday's time count too, relative to
    /// the photo address in the settings (SPEC 9.1).
    public var nasFolders: [String]
    public var presentationBuiltAt: Date?

    public init(title: String? = nil, start: Date? = nil, end: Date? = nil, deleted: Bool = false,
                favoritesOnly: Bool = false, excludedMedia: [String] = [], useNAS: Bool = false,
                nasFolders: [String] = [], presentationBuiltAt: Date? = nil) {
        self.title = title
        self.start = start
        self.end = end
        self.deleted = deleted
        self.favoritesOnly = favoritesOnly
        self.excludedMedia = excludedMedia
        self.useNAS = useNAS
        self.nasFolders = nasFolders
        self.presentationBuiltAt = presentationBuiltAt
    }

    // Every key optional: a field added later must not reset what was stored.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        start = try? c.decodeIfPresent(Date.self, forKey: .start)
        end = try? c.decodeIfPresent(Date.self, forKey: .end)
        deleted = (try? c.decodeIfPresent(Bool.self, forKey: .deleted)) ?? false
        favoritesOnly = (try? c.decodeIfPresent(Bool.self, forKey: .favoritesOnly)) ?? false
        excludedMedia = (try? c.decodeIfPresent([String].self, forKey: .excludedMedia)) ?? []
        useNAS = (try? c.decodeIfPresent(Bool.self, forKey: .useNAS)) ?? false
        nasFolders = (try? c.decodeIfPresent([String].self, forKey: .nasFolders)) ?? []
        presentationBuiltAt = try? c.decodeIfPresent(Date.self, forKey: .presentationBuiltAt)
    }
}

/// vacations.json.
public struct VacationData: Codable, Equatable, Sendable {
    /// Holiday id → the user's changes.
    public var edits: [String: VacationEdit]
    /// Starts of trips away the user didn't want as a holiday.
    public var dismissedAway: [Date]

    public init(edits: [String: VacationEdit] = [:], dismissedAway: [Date] = []) {
        self.edits = edits
        self.dismissedAway = dismissedAway
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        edits = (try? c.decodeIfPresent([String: VacationEdit].self, forKey: .edits)) ?? [:]
        dismissedAway = (try? c.decodeIfPresent([Date].self, forKey: .dismissedAway)) ?? []
    }

    public func edit(_ id: String) -> VacationEdit { edits[id] ?? VacationEdit() }

    public mutating func update(_ id: String, _ change: (inout VacationEdit) -> Void) {
        var e = edit(id)
        change(&e)
        edits[id] = e
    }
}

public enum Vacations {
    /// Holidays from the start/end events, with the user's changes laid over them. A start
    /// while one runs and an end without one are ignored.
    public static func derive(_ events: [JournalEvent], data: VacationData) -> [Vacation] {
        var raw: [Vacation] = []
        var open: Vacation?
        for e in events.chronological() {
            switch e.kind {
            case .vacationStart:
                guard open == nil else { continue }
                let title = e.value?.trimmingCharacters(in: .whitespacesAndNewlines)
                open = Vacation(id: "v" + e.id, title: title?.isEmpty == false ? title : nil, start: e.date, end: nil)
            case .vacationEnd:
                guard var v = open else { continue }
                v.end = e.date
                raw.append(v)
                open = nil
            default:
                continue
            }
        }
        if let open { raw.append(open) }

        return raw.compactMap { v -> Vacation? in
            let edit = data.edit(v.id)
            guard !edit.deleted else { return nil }
            var out = v
            out.options = edit
            if let t = edit.title?.trimmingCharacters(in: .whitespacesAndNewlines) {
                out.title = t.isEmpty ? nil : t
            }
            if let s = edit.start { out.start = s }
            if let e = edit.end { out.end = e }
            if let end = out.end, end <= out.start { out.end = v.end.map { max($0, out.start) } }
            return out
        }.sorted { $0.start < $1.start }
    }
}

extension Array where Element == Vacation {
    public var running: Vacation? { last { $0.isRunning } }

    public func containing(_ date: Date) -> Vacation? { first { $0.contains(date) } }

    public func overlaps(_ interval: DateInterval) -> Bool {
        contains { $0.start < interval.end && ($0.end ?? .distantFuture) > interval.start }
    }

    /// Notes about work: everything not recorded during a holiday. Diary entries stay out of
    /// the work log, the reports and the PC exchange.
    public func workNotes(_ notes: [Note]) -> [Note] {
        isEmpty ? notes : notes.filter { containing($0.date) == nil }
    }

    /// Visits outside holidays: hotels and restaurants aren't proposed as new places.
    public func outside(_ visits: [Visit]) -> [Visit] {
        isEmpty ? visits : visits.filter { v in !overlaps(DateInterval(start: v.arrival, end: Swift.max(v.arrival, v.departure ?? v.arrival))) }
    }
}
