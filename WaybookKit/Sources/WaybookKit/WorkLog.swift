import Foundation

// The work log: a plain text file that carries the timeline to the PC companion and the
// corrections back. Grammar and examples: docs/LOG-FORMAT.md.

public struct LogSegment: Equatable, Sendable {
    /// nil for lines added on the PC.
    public var id: String?
    public var start: Date
    public var end: Date?
    public var kind: SegmentKind
    public var placeID: String?
    public var transport: TransportMode?
    public var drove: Bool?
    public var label: String?
    public var state: EntryState?
    public var source: EntrySource?
}

public struct LogTrip: Equatable, Sendable {
    public var id: String?
    public var start: Date
    public var end: Date?
    public var state: EntryState?
}

public struct LogNote: Equatable, Sendable {
    public var id: String?
    public var date: Date
    public var language: String
    public var text: String
}

public struct LogPlace: Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: PlaceKind
    public var latitude: Double?
    public var longitude: Double?
    public var radius: Double?
}

public struct LogIssue: Equatable, Sendable {
    public var line: Int
    public var message: String
}

public struct WorkLog: Equatable, Sendable {
    public var version: Int = WaybookFormat.logVersion
    public var exportedAt: Date?
    public var exportedBy: String?
    public var timeZoneID: String?
    public var places: [LogPlace] = []
    public var trips: [LogTrip] = []
    public var segments: [LogSegment] = []
    public var notes: [LogNote] = []
    /// Ids of entries marked with a leading "x".
    public var deletions: [String] = []

    public init() {}
}

// MARK: - Writing

public struct WorkLogWriter: Sendable {
    public var calendar: WaybookCalendar
    /// For the work PC: private places are left out and private segments carry no details.
    public var anonymizePrivate: Bool

    public init(calendar: WaybookCalendar, anonymizePrivate: Bool) {
        self.calendar = calendar
        self.anonymizePrivate = anonymizePrivate
    }

    public func write(timeline: Timeline, places: [Place], notes: [Note], range: DateInterval,
                      exportedAt: Date, device: DeviceKind) -> String {
        var lines: [String] = []
        let iso = ISO8601DateFormatter()
        iso.timeZone = calendar.timeZone
        let lastDay = calendar.dayKey(range.end.addingTimeInterval(-1))
        lines.append("# waybook log v\(WaybookFormat.logVersion)")
        lines.append("# exported \(iso.string(from: exportedAt)) by \(device.rawValue)")
        lines.append("# range \(calendar.dayKey(range.start)) \(lastDay)")
        lines.append("# timezone \(calendar.timeZone.identifier)")
        lines.append("")

        for place in places.sorted(by: { $0.id < $1.id }) {
            if anonymizePrivate && place.kind == .private { continue }
            var line = "place \(place.id) \(quote(place.name)) \(place.kind.rawValue)"
            if place.kind.isWorkplace || !anonymizePrivate {
                line += String(format: " %.5f,%.5f r%.0f", place.latitude, place.longitude, place.radius)
            }
            lines.append(line)
        }
        if !places.isEmpty { lines.append("") }

        let now = exportedAt
        for trip in timeline.trips where trip.start < range.end && (trip.end ?? now) > range.start {
            lines.append("trip \(span(trip.start, trip.end)) \(trip.state.rawValue) #\(trip.id)")
        }

        struct Item { var date: Date; var line: String }
        var items: [Item] = []
        for seg in timeline.segments(overlapping: range, now: now) {
            items.append(Item(date: seg.start, line: segmentLine(seg)))
        }
        for note in notes where range.contains(note.date) {
            guard let text = note.text, note.transcriptState == .done else { continue }
            items.append(Item(date: note.date,
                              line: "\(day(note.date)) \(time(note.date)) note \(note.language) \(quote(text)) #\(note.id)"))
        }
        items.sort { $0.date < $1.date }
        lines.append(contentsOf: items.map(\.line))
        return lines.joined(separator: "\n") + "\n"
    }

    private func segmentLine(_ seg: Segment) -> String {
        var parts = [span(seg.start, seg.end), seg.kind.rawValue]
        let hide = anonymizePrivate && seg.kind == .private
        if !hide {
            if let place = seg.placeID { parts.append("at=\(place)") }
            if let t = seg.transport { parts.append("transport=\(t.rawValue)") }
            if let drove = seg.drove { parts.append(drove ? "driver" : "passenger") }
            if let label = seg.label { parts.append("label=\(quote(label))") }
        }
        if seg.source == .pc || seg.source == .import { parts.append("source=\(seg.source.rawValue)") }
        parts.append(seg.state.rawValue)
        parts.append("#\(seg.id)")
        return parts.joined(separator: " ")
    }

    /// "2026-11-17 08:31-12:15", "… 23:30-01:15+1", "… 08:05-?" while running.
    private func span(_ start: Date, _ end: Date?) -> String {
        var s = "\(day(start)) \(time(start))-"
        if let end {
            s += time(end)
            let days = dayDistance(from: calendar.dayKey(start), to: calendar.dayKey(end))
            if days > 0 { s += "+\(days)" }
        } else {
            s += "?"
        }
        return s
    }

    private func dayDistance(from a: DayKey, to b: DayKey) -> Int {
        let c = calendar.calendar.dateComponents([.day], from: calendar.startOfDay(a), to: calendar.startOfDay(b))
        return c.day ?? 0
    }

    private func day(_ date: Date) -> String { calendar.dayKey(date).description }

    private func time(_ date: Date) -> String {
        let m = calendar.minutesSinceMidnight(date)
        return String(format: "%02d:%02d", m / 60, m % 60)
    }
}

func quote(_ s: String) -> String {
    let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: "\\n")
    return "\"\(escaped)\""
}

// MARK: - Parsing

public struct WorkLogParser: Sendable {
    /// Used when the file names no time zone.
    public var fallbackTimeZone: TimeZone

    public init(fallbackTimeZone: TimeZone = .current) {
        self.fallbackTimeZone = fallbackTimeZone
    }

    public func parse(_ text: String) -> (log: WorkLog, issues: [LogIssue]) {
        var log = WorkLog()
        var issues: [LogIssue] = []
        let rawLines = text.components(separatedBy: .newlines)

        // Headers first: the time zone decides how every time is read.
        for raw in rawLines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("# ") else { continue }
            let words = line.dropFirst(2).split(separator: " ", maxSplits: 1).map(String.init)
            guard words.count == 2 else { continue }
            switch words[0] {
            case "timezone": log.timeZoneID = words[1]
            case "exported":
                let p = words[1].split(separator: " ")
                if let first = p.first { log.exportedAt = ISO8601DateFormatter().date(from: String(first)) }
                if p.count >= 3, p[1] == "by" { log.exportedBy = String(p[2]) }
            case "waybook":
                if let v = Int(words[1].replacingOccurrences(of: "log v", with: "")) { log.version = v }
            default: break
            }
        }
        let tz = log.timeZoneID.flatMap(TimeZone.init(identifier:)) ?? fallbackTimeZone
        let calendar = WaybookCalendar(timeZone: tz)

        for (index, raw) in rawLines.enumerated() {
            let number = index + 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            do {
                var tokens = try tokenize(line)
                var deleted = false
                if tokens.first == "x" {
                    deleted = true
                    tokens.removeFirst()
                }
                let id = tokens.last.flatMap { $0.hasPrefix("#") && $0.count > 1 ? String($0.dropFirst()) : nil }
                if id != nil { tokens.removeLast() }
                if deleted {
                    guard let id else { throw ParseError("a deleted line needs its #id") }
                    log.deletions.append(id)
                    continue
                }
                guard let head = tokens.first else { continue }
                switch head {
                case "place": log.places.append(try parsePlace(tokens))
                case "trip":
                    let (start, end, rest) = try parseSpan(Array(tokens.dropFirst()), calendar: calendar)
                    log.trips.append(LogTrip(id: id, start: start, end: end,
                                             state: rest.compactMap(EntryState.init(rawValue:)).first))
                default:
                    if tokens.count >= 4, tokens[2] == "note" {
                        log.notes.append(try parseNote(tokens, id: id, calendar: calendar))
                    } else {
                        log.segments.append(try parseSegment(tokens, id: id, calendar: calendar))
                    }
                }
            } catch let error as ParseError {
                issues.append(LogIssue(line: number, message: error.message))
            } catch {
                issues.append(LogIssue(line: number, message: "\(error)"))
            }
        }
        return (log, issues)
    }

    struct ParseError: Error {
        var message: String
        init(_ message: String) { self.message = message }
    }

    private func parsePlace(_ t: [String]) throws -> LogPlace {
        guard t.count >= 4, let kind = PlaceKind(rawValue: t[3]) else {
            throw ParseError("place needs: place <id> \"<name>\" <kind>")
        }
        var place = LogPlace(id: t[1], name: t[2], kind: kind)
        for token in t.dropFirst(4) {
            if token.hasPrefix("r"), let r = Double(token.dropFirst()) {
                place.radius = r
            } else {
                let c = token.split(separator: ",").compactMap { Double($0) }
                if c.count == 2 {
                    place.latitude = c[0]
                    place.longitude = c[1]
                }
            }
        }
        return place
    }

    private func parseNote(_ t: [String], id: String?, calendar: WaybookCalendar) throws -> LogNote {
        guard let day = DayKey(t[0]), let at = hm(t[1]), t.count >= 5 else {
            throw ParseError("note needs: <date> <HH:MM> note <lang> \"<text>\"")
        }
        return LogNote(id: id, date: calendar.date(day, hour: at.0, minute: at.1), language: t[3], text: t[4])
    }

    private func parseSegment(_ t: [String], id: String?, calendar: WaybookCalendar) throws -> LogSegment {
        let (start, end, rest) = try parseSpan(t, calendar: calendar)
        guard let kindToken = rest.first, let kind = SegmentKind(rawValue: kindToken) else {
            throw ParseError("unknown kind '\(rest.first ?? "")' (work, travel, break, private)")
        }
        var seg = LogSegment(id: id, start: start, end: end, kind: kind)
        for token in rest.dropFirst() {
            if let eq = token.firstIndex(of: "=") {
                let key = String(token[..<eq])
                let value = String(token[token.index(after: eq)...])
                switch key {
                case "at": seg.placeID = value
                case "transport":
                    guard let tm = TransportMode(rawValue: value) else { throw ParseError("unknown transport '\(value)'") }
                    seg.transport = tm
                case "label": seg.label = value
                case "source": seg.source = EntrySource(rawValue: value)
                default: throw ParseError("unknown attribute '\(key)'")
                }
            } else if token == "driver" {
                seg.drove = true
            } else if token == "passenger" {
                seg.drove = false
            } else if let state = EntryState(rawValue: token) {
                seg.state = state
            } else {
                throw ParseError("unexpected '\(token)'")
            }
        }
        return seg
    }

    /// "<date> <HH:MM>-<HH:MM>[+N]" or "-?" for running; returns the remaining tokens.
    private func parseSpan(_ t: [String], calendar: WaybookCalendar) throws -> (Date, Date?, [String]) {
        guard t.count >= 2, let day = DayKey(t[0]) else { throw ParseError("expected a date like 2026-11-17") }
        let parts = t[1].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, let from = hm(parts[0]) else { throw ParseError("expected a time span like 08:30-12:15") }
        let start = calendar.date(day, hour: from.0, minute: from.1)
        var end: Date?
        if parts[1] != "?" {
            var endText = parts[1]
            var plusDays = 0
            if let plus = endText.firstIndex(of: "+") {
                plusDays = Int(endText[endText.index(after: plus)...]) ?? 0
                endText = String(endText[..<plus])
            }
            guard let to = hm(endText) else { throw ParseError("expected a time span like 08:30-12:15") }
            end = calendar.date(calendar.adding(days: plusDays, to: day), hour: to.0, minute: to.1)
            if end! <= start { throw ParseError("end is not after start (use +1 for the next day)") }
        }
        return (start, end, Array(t.dropFirst(2)))
    }

    private func hm(_ s: String) -> (Int, Int)? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0...23).contains(p[0]), (0...59).contains(p[1]) else { return nil }
        return (p[0], p[1])
    }

    /// Splits on spaces; double quotes group, with \" \\ \n escapes inside. `key="a b"` stays
    /// one token with the quotes removed.
    func tokenize(_ line: String) throws -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var hasToken = false
        var chars = line.makeIterator()
        while let c = chars.next() {
            if inQuotes {
                if c == "\\" {
                    guard let n = chars.next() else { throw ParseError("unfinished escape") }
                    current.append(n == "n" ? "\n" : n)
                } else if c == "\"" {
                    inQuotes = false
                } else {
                    current.append(c)
                }
            } else if c == "\"" {
                inQuotes = true
                hasToken = true
            } else if c == " " || c == "\t" {
                if hasToken { tokens.append(current) }
                current = ""
                hasToken = false
            } else {
                current.append(c)
                hasToken = true
            }
        }
        if inQuotes { throw ParseError("missing closing quote") }
        if hasToken { tokens.append(current) }
        return tokens
    }
}

// MARK: - Import

public struct ImportConflict: Equatable, Sendable, Identifiable {
    public var id: String
    public var phone: Segment
    public var file: Segment
}

public struct ImportPlan: Equatable, Sendable {
    public var edits: [TimelineEdit] = []
    public var notes: [Note] = []
    public var places: [Place] = []
    public var conflicts: [ImportConflict] = []
    public var issues: [LogIssue] = []
    public var unchanged = 0

    public var isEmpty: Bool { edits.isEmpty && notes.isEmpty && places.isEmpty && conflicts.isEmpty }
}

public enum WorkLogImporter {
    /// Compares a corrected log with the current data. Times in the log have minute
    /// precision; a time whose minute didn't change keeps its seconds.
    public static func plan(_ log: WorkLog, timeline: Timeline, overrides: Overrides, notes: [Note],
                            places: [Place], now: Date) -> ImportPlan {
        var plan = ImportPlan()
        let exportedAt = log.exportedAt ?? .distantPast

        func changedAfterExport(_ id: String) -> Bool {
            (overrides.segments[id]?.updatedAt ?? .distantPast) > exportedAt
        }

        for entry in log.segments {
            guard let id = entry.id else {
                plan.edits.append(.add(Segment(id: "", start: entry.start, end: entry.end, kind: entry.kind,
                                               placeID: entry.placeID, transport: entry.transport,
                                               drove: entry.drove, label: entry.label,
                                               state: entry.state ?? .edited, source: entry.source ?? .import)))
                continue
            }
            guard let current = timeline.segments.first(where: { $0.id == id }) else {
                if isPCMade(id) {
                    // Added on the PC and not imported yet: keep its id, so the next import of
                    // the same file updates it instead of adding it again.
                    plan.edits.append(.add(Segment(id: id, start: entry.start, end: entry.end, kind: entry.kind,
                                                   placeID: entry.placeID, transport: entry.transport,
                                                   drove: entry.drove, label: entry.label,
                                                   state: entry.state ?? .edited, source: entry.source ?? .pc)))
                } else {
                    plan.issues.append(LogIssue(line: 0, message: "#\(id) no longer exists; skipped"))
                }
                continue
            }
            var merged = current
            if !sameMinute(current.start, entry.start) { merged.start = entry.start }
            if let e = entry.end {
                if current.end == nil || !sameMinute(current.end!, e) { merged.end = e }
            } else {
                merged.end = current.end
            }
            merged.kind = entry.kind
            merged.placeID = entry.placeID
            merged.transport = entry.transport
            merged.drove = entry.drove
            merged.label = entry.label

            if merged == current {
                if entry.state == .confirmed, current.state == .detected {
                    plan.edits.append(.confirm([id]))
                } else {
                    plan.unchanged += 1
                }
                continue
            }
            if current.isRunning {
                plan.issues.append(LogIssue(line: 0, message: "#\(id) is still running on the phone; skipped"))
                continue
            }
            if changedAfterExport(id) {
                plan.conflicts.append(ImportConflict(id: id, phone: current, file: merged))
            } else {
                plan.edits.append(.update(merged))
            }
        }

        for id in log.deletions {
            if let seg = timeline.segments.first(where: { $0.id == id }) {
                if seg.isRunning || changedAfterExport(id) {
                    plan.issues.append(LogIssue(line: 0, message: "#\(id) was not deleted (changed on the phone or running)"))
                } else {
                    plan.edits.append(.delete(id))
                }
            } else if timeline.trips.contains(where: { $0.id == id }) {
                plan.edits.append(.deleteTrip(id))
            }
        }

        for entry in log.trips {
            if let id = entry.id, let current = timeline.trips.first(where: { $0.id == id }) {
                var merged = current
                if !sameMinute(current.start, entry.start) { merged.start = entry.start }
                if let e = entry.end, current.end == nil || !sameMinute(current.end!, e) { merged.end = e }
                if merged != current { plan.edits.append(.updateTrip(merged)) }
            } else if entry.id.map(isPCMade) ?? true {
                plan.edits.append(.addTrip(Trip(id: entry.id ?? "", start: entry.start, end: entry.end, state: .edited)))
            }
        }

        for entry in log.notes {
            if let id = entry.id, var note = notes.first(where: { $0.id == id }) {
                if note.text != entry.text {
                    note.text = entry.text
                    note.transcriptState = .done
                    note.confirmed = true
                    plan.notes.append(note)
                }
            } else if entry.id.map(isPCMade) ?? true,
                      // A meeting the phone already read from its own calendar.
                      !notes.contains(where: { sameMinute($0.date, entry.date) && $0.text == entry.text }) {
                plan.notes.append(Note(id: entry.id ?? WaybookID.make(), date: entry.date, language: entry.language,
                                       device: .pc, text: entry.text, transcriptState: .done, confirmed: true))
            }
        }

        for entry in log.places {
            if var place = places.first(where: { $0.id == entry.id }) {
                var changed = place
                changed.name = entry.name
                changed.kind = entry.kind
                if let lat = entry.latitude, let lon = entry.longitude {
                    changed.latitude = lat
                    changed.longitude = lon
                }
                if let r = entry.radius { changed.radius = r }
                if !approximatelyEqual(changed, place) {
                    place = changed
                    plan.places.append(place)
                }
            } else if let lat = entry.latitude, let lon = entry.longitude {
                plan.places.append(Place(id: entry.id, name: entry.name, kind: entry.kind,
                                         latitude: lat, longitude: lon, radius: entry.radius ?? 150))
            }
        }
        return plan
    }

    /// Ids the PC companion gives the entries it adds ("pc" + 10 hex characters).
    static func isPCMade(_ id: String) -> Bool { id.hasPrefix("pc") }

    static func sameMinute(_ a: Date, _ b: Date) -> Bool {
        Int(a.timeIntervalSince1970 / 60) == Int(b.timeIntervalSince1970 / 60)
    }

    /// The log keeps coordinates to 5 decimals (about 1 m); smaller differences are noise.
    static func approximatelyEqual(_ a: Place, _ b: Place) -> Bool {
        a.name == b.name && a.kind == b.kind && abs(a.latitude - b.latitude) < 0.00002
            && abs(a.longitude - b.longitude) < 0.00002 && abs(a.radius - b.radius) < 1
    }
}
