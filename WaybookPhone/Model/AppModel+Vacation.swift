import Foundation
import WaybookKit

/// Private holidays (SPEC 9): holiday mode, the diary, absences for the employer version.
extension AppModel {
    var runningVacation: Vacation? { vacations.running }

    /// Notes about work: diary entries of holidays stay out of the work log, the reports and
    /// the PC exchange.
    var workNotes: [Note] { vacations.workNotes(notes) }

    /// `date` in the past for a trip away that is still going on (SPEC 9.2).
    func startVacation(title: String?, at date: Date? = nil) {
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        record(.vacationStart, at: date, value: t?.isEmpty == false ? t : nil)
        if let date, now.timeIntervalSince(date) >= 30 * 60 {
            dropDetectedTrip(at: now)
            dropDetectedTrips(in: DateInterval(start: date, end: now))
        }
    }

    func endVacation() {
        record(.vacationEnd)
    }

    /// A holiday entered afterwards. Both events go in at once, so the start never pairs
    /// with a later holiday's end in between. false when it overlaps another one.
    @discardableResult
    func addVacation(title: String, start: Date, end: Date) -> Bool {
        guard end > start, !vacations.overlaps(DateInterval(start: start, end: end)) else { return false }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        receive([JournalEvent(date: start, kind: .vacationStart, device: .phone, value: t.isEmpty ? nil : t),
                 JournalEvent(date: end, kind: .vacationEnd, device: .phone)])
        dropDetectedTrips(in: DateInterval(start: start, end: end))
        return true
    }

    func updateVacation(_ id: String, _ change: (inout VacationEdit) -> Void) {
        do {
            try store.updateVacationData { $0.update(id, change) }
        } catch {
            message = String(localized: "Could not save: \(error.localizedDescription)")
        }
        rebuild()
        // New dates can take in a weekend trip that was detected as a business trip.
        if let v = vacation(id) { dropDetectedTrips(in: v.interval(now: now)) }
        updateVacationTracking()
    }

    func vacation(_ id: String) -> Vacation? { vacations.first { $0.id == id } }

    var homePlace: Place? { places.first(where: { $0.id == Place.homeID }) ?? places.first(where: { $0.kind == .home }) }

    /// Weekend, public holiday, absence or holiday: no workday.
    func isDayOff(_ day: DayKey) -> Bool {
        !employerDay(day).isWorkday || dayData.absence(day) != nil
            || vacations.containing(calendar.date(day, hour: 12)) != nil
    }

    /// The route is recorded during a holiday or on a day off, but only while farther from
    /// home than the away radius (SPEC 9.2): a holiday at home needs no track.
    var shouldRecordRoute: Bool {
        let holiday = runningVacation != nil
        guard holiday || isDayOff(today) else { return false }
        if lastPoint == nil { lastPoint = store.track(from: now.addingTimeInterval(-6 * 3600), to: now).last }
        guard let p = lastPoint,
              let away = AwayDetector.isAway(lat: p.lat, lon: p.lon, home: homePlace, radius: settings.awayRadiusKm * 1000)
        else { return holiday }  // position or home unknown: a holiday records until the first fix
        return away
    }

    func updateVacationTracking() {
        location.setVacationTracking(shouldRecordRoute && !isDemo, precise: settings.vacationPreciseTrack)
    }

    /// Holiday started while a detected business trip runs: it was the drive to the holiday.
    func dropDetectedTrip(at date: Date) {
        guard let trip = timeline.runningTrip, trip.state == .detected else { return }
        record(.tripDetectedEnd, at: max(date, trip.start))
        location.setTripTracking(false)
        let interval = DateInterval(start: trip.start, end: max(trip.start, date))
        let legs = timeline.segments(overlapping: interval, now: now)
            .filter { $0.source == .track && $0.state == .detected && !$0.isRunning }
            .map(\.id)
        let edits: [TimelineEdit] = [TimelineEdit.deleteTrip(trip.id)] + legs.map { TimelineEdit.delete($0) }
        apply(edits)
    }

    /// Finished business trips that were only detected and lie mostly inside a holiday were
    /// private: they go, with their legs.
    func dropDetectedTrips(in interval: DateInterval) {
        var edits: [TimelineEdit] = []
        for trip in timeline.trips where trip.state == .detected {
            guard let end = trip.end, end > trip.start else { continue }
            let overlap = min(end, interval.end).timeIntervalSince(max(trip.start, interval.start))
            guard overlap > 0, overlap * 2 >= end.timeIntervalSince(trip.start) else { continue }
            edits.append(.deleteTrip(trip.id))
            let legs = timeline.segments(overlapping: DateInterval(start: trip.start, end: end), now: now)
                .filter { $0.source == .track && $0.state == .detected && !$0.isRunning }
            edits += legs.map { TimelineEdit.delete($0.id) }
        }
        if !edits.isEmpty { apply(edits) }
    }

    // MARK: - Trips away (SPEC 9.2)

    /// Trips away of the last 60 days that could still become a holiday. Reads the track
    /// files, so the search runs off the main thread.
    func awaySuggestions() async -> [AwayPeriod] {
        guard let home = homePlace else { return [] }
        let store = self.store, now = self.now, radius = settings.awayRadiusKm * 1000
        let interval = DateInterval(start: now.addingTimeInterval(-60 * 86_400), end: now)
        let periods = await Task.detached(priority: .utility) {
            let visits = store.visits.filter { $0.arrival < interval.end && ($0.departure ?? .distantFuture) > interval.start }
            return AwayDetector.periods(points: store.track(from: interval.start, to: interval.end), visits: visits,
                                        home: home, radius: radius, now: now)
        }.value
        return AwayDetector.suggestions(periods, calendar: calendar, now: self.now, isDayOff: { self.isDayOff($0) },
                                        vacations: vacations, trips: timeline.trips,
                                        dismissed: store.vacationData.dismissedAway)
    }

    /// "Goslar": the town farthest from home.
    func placeName(of period: AwayPeriod) -> String? {
        geodata.townName(lat: period.farLat, lon: period.farLon)
    }

    func makeHoliday(from period: AwayPeriod) {
        let title = placeName(of: period)
        if let end = period.end {
            if !addVacation(title: title ?? "", start: period.start, end: end) {
                message = String(localized: "These days overlap another holiday.")
            }
        } else {
            startVacation(title: title, at: period.start)
        }
    }

    func dismissAway(_ period: AwayPeriod) {
        let cutoff = now.addingTimeInterval(-120 * 86_400)
        do {
            try store.updateVacationData { data in
                data.dismissedAway = data.dismissedAway.filter { $0 > cutoff } + [period.start]
            }
        } catch {
            message = String(localized: "Could not save: \(error.localizedDescription)")
        }
    }

    // MARK: - Diary

    var diaryBuilder: DiaryBuilder { DiaryBuilder(places: places, geodata: geodata, calendar: calendar) }

    func diary(_ vacation: Vacation) -> [DiaryDay] {
        let store = self.store
        return diaryBuilder.days(vacation, location: { store.location(in: $0) }, notes: notes, now: now)
    }

    /// A typed diary entry at `date` (now, or a moment of an earlier holiday day).
    func addTypedNote(_ text: String, at date: Date) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let note = Note(id: WaybookID.make(), date: date, language: settings.dictationLanguage, device: .phone,
                        text: t, transcriptState: .done, confirmed: true)
        save(note: note)
        record(.note, noteID: note.id, at: date)
    }

    /// "Holiday · August 2026" until it is named.
    func title(of vacation: Vacation) -> String {
        if let t = vacation.title { return t }
        let month = vacation.start.formatted(.dateTime.month(.wide).year())
        return String(localized: "Holiday · \(month)")
    }

    /// "3–17 August 2026", or "since 3 August" while it runs.
    func dates(of vacation: Vacation) -> String {
        guard let end = vacation.end else {
            return String(localized: "since \(vacation.start.formatted(.dateTime.day().month(.wide)))")
        }
        return (vacation.start..<max(end, vacation.start.addingTimeInterval(60)))
            .formatted(.interval.day().month(.wide).year())
    }

    // MARK: - Absences

    /// Workdays of the holiday without work and without an absence yet.
    func vacationWorkdays(_ vacation: Vacation) -> [DayKey] {
        vacation.days(calendar: calendar, now: min(now, vacation.end ?? now)).filter { day in
            let e = employerDay(day)
            return e.isWorkday && e.holiday == nil && dayData.absence(day) == nil && totals(on: day).active == 0
        }
    }

    /// The absence kind for holidays: "vacation" if configured, else the first that keeps
    /// the target.
    var vacationAbsenceType: AbsenceType? {
        policies.absenceTypes.first { $0.id == "vacation" } ?? policies.absenceTypes.first { $0.creditsTarget }
    }

    func markVacationAbsences(_ vacation: Vacation) {
        guard let type = vacationAbsenceType else { return }
        setAbsence(type.id, on: vacationWorkdays(vacation))
    }
}
