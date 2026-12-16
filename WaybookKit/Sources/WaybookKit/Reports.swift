import Foundation

public enum ReportKind: String, Codable, CaseIterable, Sendable {
    /// For the user: real times, places, descriptions, both balances.
    case real
    /// For the employer: the employer version only, no real times, no separate balance.
    case employer
}

public enum ReportDayType: Equatable, Sendable {
    case workday, weekend
    case holiday(String)
    /// Absence type id.
    case absence(String)
}

public struct ReportDay: Equatable, Sendable {
    public var day: DayKey
    public var type: ReportDayType
    public var start: Date?
    public var end: Date?
    public var work: TimeInterval = 0
    public var travel: TimeInterval = 0
    public var breaks: TimeInterval = 0
    public var total: TimeInterval = 0
    public var target: TimeInterval = 0
    /// What the day adds to the overtime balance.
    public var overtime: TimeInterval = 0
    /// What the day adds to the separate balance (real report only).
    public var separate: TimeInterval = 0
    /// Moved from the overtime balance to registered overtime on this day.
    public var registered: TimeInterval = 0
    public var places: [String] = []
    public var transport: [TransportMode] = []
    /// Display name of the absence, if the day is one.
    public var absenceName: String?
    public var homeOffice = false
    public var trip = false
    /// Real report only.
    public var notes: [String] = []
    /// Real report only: some of the day is still as detected.
    public var unconfirmed = false
}

public struct ReportTrip: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var destinations: [String]
    public var transport: [TransportMode]
}

public struct ReportAbsenceType: Equatable, Sendable {
    public var id: String
    /// nil for a built-in kind: `ReportLabels.absenceNames` has its name.
    public var name: String?
}

public struct Report: Equatable, Sendable {
    public var kind: ReportKind
    public var first: DayKey
    public var last: DayKey
    public var days: [ReportDay]
    public var trips: [ReportTrip]
    public var overtimeBefore: TimeInterval
    public var overtimeAfter: TimeInterval
    /// Real report only (zero in the employer report).
    public var separateBefore: TimeInterval
    public var separateAfter: TimeInterval
    public var registeredBefore: TimeInterval = 0
    public var registeredAfter: TimeInterval = 0

    public var work: TimeInterval { days.map(\.work).reduce(0, +) }
    public var travel: TimeInterval { days.map(\.travel).reduce(0, +) }
    public var breaks: TimeInterval { days.map(\.breaks).reduce(0, +) }
    public var total: TimeInterval { days.map(\.total).reduce(0, +) }
    public var target: TimeInterval { days.map(\.target).reduce(0, +) }
    public var overtime: TimeInterval { days.map(\.overtime).reduce(0, +) }
    public var separate: TimeInterval { days.map(\.separate).reduce(0, +) }
    public var registered: TimeInterval { days.map(\.registered).reduce(0, +) }
    /// Absence kinds to count in the summary: the configured ones, then any others used.
    public var absenceTypes: [ReportAbsenceType] = []

    public func absenceDays(_ id: String) -> Int { days.filter { $0.type == .absence(id) }.count }
    public var unconfirmedDays: Int { days.filter(\.unconfirmed).count }
}

/// Words the report needs, in the user's language (the phone fills them from its catalog).
public struct ReportLabels: Sendable {
    public var realTitle = "Working time (real)"
    public var employerTitle = "Working time"
    public var date = "Date"
    public var weekday = "Day"
    public var start = "Start"
    public var end = "End"
    public var work = "Work"
    public var travel = "Travel"
    public var breaks = "Breaks"
    public var total = "Total"
    public var target = "Target"
    public var overtime = "Overtime"
    public var separate = "Not reported"
    public var places = "Places"
    public var transport = "Transport"
    public var notes = "Descriptions"
    public var remark = "Remark"
    public var workday = ""
    public var weekend = "Weekend"
    /// Names of the built-in absence kinds; policy.yaml names win over these.
    public var absenceNames = ["vacation": "Vacation", "sick": "Sick", "timeOff": "Overtime off", "other": "Special leave"]
    /// "Urlaub (days)" in the summary.
    public var days = "days"
    public var homeOffice = "Home office"
    public var businessTrip = "Business trip"
    public var unconfirmed = "unconfirmed"
    public var sum = "Sum"
    public var overtimeBefore = "Overtime balance at the start"
    public var overtimeAfter = "Overtime balance at the end"
    public var separateBefore = "Not reported at the start"
    public var separateAfter = "Not reported at the end"
    /// "Angemeldete Überstunden": moved out of the overtime balance.
    public var registered = "Registered overtime"
    public var registeredBefore = "Registered overtime at the start"
    public var registeredAfter = "Registered overtime at the end"
    public var trips = "Business trips"
    public var destinations = "Destinations"
    /// Sunday first, like `Calendar.weekday`.
    public var weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    public var modes: [TransportMode: String] = [.car: "Car", .train: "Train", .plane: "Plane", .bus: "Bus",
                                                 .bike: "Bike", .walk: "Walk", .other: "Other"]

    public init() {}

    public func title(_ kind: ReportKind) -> String { kind == .real ? realTitle : employerTitle }

    public func remark(_ day: ReportDay) -> String {
        var parts: [String] = []
        switch day.type {
        case .workday: break
        case .weekend: parts.append(weekend)
        case .holiday(let name): parts.append(name)
        case .absence(let id): parts.append(day.absenceName ?? absenceNames[id] ?? id)
        }
        if day.registered != 0 { parts.append("\(registered) \(ReportFormat.duration(day.registered, sign: true))") }
        if day.trip { parts.append(businessTrip) }
        if day.homeOffice { parts.append(homeOffice) }
        if day.unconfirmed { parts.append(unconfirmed) }
        return parts.joined(separator: ", ")
    }
}

public enum ReportBuilder {
    public static func build(_ kind: ReportKind, from first: DayKey, to last: DayKey, timeline: Timeline,
                             engine: EmployerEngine, places: [Place], notes: [Note], now: Date) -> Report {
        let cal = engine.calendar
        let result = engine.compute(from: first, to: last, timeline: timeline, now: now)
        let names = Dictionary(places.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        func name(_ absence: String) -> String? { engine.policies.absenceType(absence).name }
        var days: [ReportDay] = []
        for e in result.days {
            let di = cal.dayInterval(e.day)
            var d = ReportDay(day: e.day, type: .workday)
            if let a = e.absence {
                d.type = .absence(a)
                d.absenceName = name(a)
            } else if let h = e.holiday {
                d.type = .holiday(h)
            } else if !e.isWorkday {
                d.type = .weekend
            }
            // Days before the balance start weren't recorded with Waybook: no target, no overtime.
            let counted = e.day >= engine.policies.balancesStart
            d.target = counted ? e.target : 0
            d.overtime = counted ? e.overtime : 0
            d.registered = counted ? e.registered : 0
            d.trip = e.isTripDay
            d.homeOffice = e.isHomeOffice
            switch kind {
            case .employer:
                d.start = e.start
                d.end = e.end
                d.work = e.work
                d.travel = e.travel
                d.breaks = e.breaks
                d.total = e.reported
                d.places = unique(e.segments.filter { $0.kind.isActive }.compactMap { $0.placeID.flatMap { names[$0] } })
                d.transport = unique(e.segments.filter { $0.kind == .travel }.compactMap(\.transport))
            case .real:
                let segs = timeline.segments(overlapping: di, now: now).filter { $0.kind != .private }
                let active = segs.filter { $0.kind == .work || $0.kind == .travel }
                d.start = active.map { max($0.start, di.start) }.min()
                d.end = active.map { min($0.end(or: now), di.end) }.max()
                d.work = e.real.work
                d.travel = e.real.travel
                d.breaks = e.real.breaks
                d.total = e.real.active
                d.separate = counted ? e.toSeparate : 0
                d.places = unique(active.compactMap { $0.placeID.flatMap { names[$0] } })
                d.transport = unique(active.filter { $0.kind == .travel }.compactMap(\.transport))
                // With the time written, or the times the description refers to.
                d.notes = notes.filter { di.contains($0.date) && $0.transcriptState == .done }
                    .sorted { $0.date < $1.date }
                    .compactMap { note -> String? in
                        guard let text = note.text else { return nil }
                        let pieces = DescriptionTimes.pieces(text, at: note.date, calendar: cal)
                        guard !pieces.isEmpty else { return "\(ReportFormat.time(note.date, calendar: cal)) \(text)" }
                        return pieces.map { "\(ReportFormat.time($0.start, calendar: cal))–\(ReportFormat.time($0.end, calendar: cal)) \($0.text)" }
                            .joined(separator: " / ")
                    }
                d.unconfirmed = segs.contains { $0.state == .detected && !$0.isRunning }
            }
            days.append(d)
        }

        let range = DateInterval(start: cal.dayInterval(first).start, end: cal.dayInterval(last).end)
        var trips: [ReportTrip] = []
        for trip in timeline.trips.sorted(by: { $0.start < $1.start }) {
            let end = trip.end ?? now
            guard trip.start < range.end, end > range.start else { continue }
            let segs = timeline.segments(overlapping: DateInterval(start: trip.start, end: max(end, trip.start)), now: now)
            let destinations = unique(segs.filter { $0.kind == .work }.compactMap { s -> String? in
                guard let id = s.placeID, id != Place.officeID, id != Place.homeID else { return nil }
                return names[id]
            })
            let modes = unique(segs.filter { $0.kind == .travel }.compactMap(\.transport))
            switch kind {
            case .real:
                trips.append(ReportTrip(start: trip.start, end: end, destinations: destinations, transport: modes))
            case .employer:
                // The employer sees the trip in the employer version's times: from its first
                // travel to its last, clipped and rounded like the days.
                let all = result.days.flatMap(\.segments).filter { $0.kind.isActive && $0.end > trip.start && $0.start < end }
                let travel = all.filter { $0.kind == .travel }
                let pieces = travel.isEmpty ? all : travel
                guard let s = pieces.map(\.start).min(), let e = pieces.map(\.end).max(), e > s else { continue }
                trips.append(ReportTrip(start: s, end: e, destinations: destinations, transport: modes))
            }
        }

        var report = Report(kind: kind, first: first, last: last, days: days, trips: trips,
                            overtimeBefore: result.overtimeBefore, overtimeAfter: result.overtimeAfter,
                            separateBefore: kind == .real ? result.separateBefore : 0,
                            separateAfter: kind == .real ? result.separateAfter : 0)
        report.registeredBefore = result.registeredBefore
        report.registeredAfter = result.registeredAfter
        var ids = engine.policies.absenceTypes.map(\.id)
        for d in days {
            if case .absence(let id) = d.type, !ids.contains(id) { ids.append(id) }
        }
        report.absenceTypes = ids.map { ReportAbsenceType(id: $0, name: name($0)) }
        return report
    }

    private static func unique<T: Hashable>(_ items: [T]) -> [T] {
        var seen = Set<T>()
        return items.filter { seen.insert($0).inserted }
    }
}

// MARK: - Formatting

public enum ReportFormat {
    /// "7:30", "-0:45", with `sign` "+7:30".
    public static func duration(_ t: TimeInterval, sign: Bool = false) -> String {
        let minutes = Int((abs(t) / 60).rounded())
        let prefix = t < 0 && minutes > 0 ? "-" : (sign && minutes > 0 ? "+" : "")
        return prefix + "\(minutes / 60):" + String(format: "%02d", minutes % 60)
    }

    public static func time(_ d: Date?, calendar: WaybookCalendar) -> String {
        guard let d else { return "" }
        let c = calendar.calendar.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// The rows of the day table, as shown in the PDF and written to the CSV.
    public static func header(_ kind: ReportKind, _ l: ReportLabels) -> [String] {
        var h = [l.date, l.weekday, l.start, l.end, l.work, l.travel, l.breaks, l.total, l.target, l.overtime]
        if kind == .real { h.append(l.separate) }
        h += [l.places, l.transport, l.remark]
        if kind == .real { h.append(l.notes) }
        return h
    }

    public static func row(_ d: ReportDay, kind: ReportKind, labels l: ReportLabels, calendar: WaybookCalendar) -> [String] {
        let empty = d.total == 0
        func dur(_ t: TimeInterval) -> String { empty && t == 0 ? "" : duration(t) }
        var r = [d.day.description, l.weekdays[(calendar.weekday(d.day) - 1) % 7],
                 time(d.start, calendar: calendar), time(d.end, calendar: calendar),
                 dur(d.work), dur(d.travel), dur(d.breaks), dur(d.total),
                 d.target == 0 ? "" : duration(d.target), duration(d.overtime, sign: true)]
        if kind == .real { r.append(d.separate == 0 ? "" : duration(d.separate, sign: true)) }
        r += [d.places.joined(separator: ", "), d.transport.map { l.modes[$0] ?? $0.rawValue }.joined(separator: ", "),
              l.remark(d)]
        if kind == .real { r.append(d.notes.joined(separator: " / ")) }
        return r
    }

    public static func sumRow(_ r: Report, labels l: ReportLabels) -> [String] {
        var s = [l.sum, "", "", "", duration(r.work), duration(r.travel), duration(r.breaks), duration(r.total),
                 duration(r.target), duration(r.overtime, sign: true)]
        if r.kind == .real { s.append(duration(r.separate, sign: true)) }
        s += ["", "", ""]
        if r.kind == .real { s.append("") }
        return s
    }

    /// Label/value lines under the table.
    public static func summary(_ r: Report, labels l: ReportLabels) -> [(String, String)] {
        var s = [(l.overtimeBefore, duration(r.overtimeBefore, sign: true)),
                 (l.overtimeAfter, duration(r.overtimeAfter, sign: true))]
        // Only once something was moved there: most months never see it.
        if r.registeredBefore != 0 || r.registeredAfter != 0 || r.registered != 0 {
            s += [(l.registeredBefore, duration(r.registeredBefore, sign: true)),
                  (l.registeredAfter, duration(r.registeredAfter, sign: true))]
        }
        if r.kind == .real {
            s += [(l.separateBefore, duration(r.separateBefore, sign: true)),
                  (l.separateAfter, duration(r.separateAfter, sign: true))]
        }
        s += r.absenceTypes.map { ("\($0.name ?? l.absenceNames[$0.id] ?? $0.id) (\(l.days))", "\(r.absenceDays($0.id))") }
        return s
    }

    public static func tripHeader(_ l: ReportLabels) -> [String] {
        [l.start, l.end, l.destinations, l.transport]
    }

    public static func tripRow(_ t: ReportTrip, labels l: ReportLabels, calendar: WaybookCalendar) -> [String] {
        func stamp(_ d: Date) -> String { "\(calendar.dayKey(d)) \(time(d, calendar: calendar))" }
        return [stamp(t.start), stamp(t.end), t.destinations.joined(separator: ", "),
                t.transport.map { l.modes[$0] ?? $0.rawValue }.joined(separator: ", ")]
    }

    /// Semicolon-separated with a BOM, the way German Excel opens CSV files without asking.
    public static func csv(_ r: Report, labels l: ReportLabels, calendar: WaybookCalendar) -> String {
        func line(_ cells: [String]) -> String {
            cells.map { c in
                c.contains(";") || c.contains("\"") || c.contains("\n")
                    ? "\"" + c.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : c
            }.joined(separator: ";")
        }
        var lines = [line(["\(l.title(r.kind)) \(r.first) – \(r.last)"]), line(header(r.kind, l))]
        lines += r.days.map { line(row($0, kind: r.kind, labels: l, calendar: calendar)) }
        lines.append(line(sumRow(r, labels: l)))
        lines.append("")
        lines += summary(r, labels: l).map { line([$0.0, $0.1]) }
        if !r.trips.isEmpty {
            lines.append("")
            lines.append(line([l.trips]))
            lines.append(line(tripHeader(l)))
            lines += r.trips.map { line(tripRow($0, labels: l, calendar: calendar)) }
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}
