import Foundation
import WaybookKit

/// Private holidays (SPEC 9): holiday mode, the diary, absences for the employer version.
extension AppModel {
    var runningVacation: Vacation? { vacations.running }

    /// Notes about work: diary entries of holidays stay out of the work log, the reports and
    /// the PC exchange.
    var workNotes: [Note] { vacations.workNotes(notes) }

    func startVacation(title: String?) {
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        record(.vacationStart, value: t?.isEmpty == false ? t : nil)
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
        return true
    }

    func updateVacation(_ id: String, _ change: (inout VacationEdit) -> Void) {
        do {
            try store.updateVacationData { $0.update(id, change) }
        } catch {
            message = String(localized: "Could not save: \(error.localizedDescription)")
        }
        rebuild()
        updateVacationTracking()
    }

    func vacation(_ id: String) -> Vacation? { vacations.first { $0.id == id } }

    func updateVacationTracking() {
        location.setVacationTracking(runningVacation != nil && !isDemo, precise: settings.vacationPreciseTrack)
    }

    /// Holiday started while a detected business trip runs: it was the drive to the holiday.
    func dropDetectedTrip(at date: Date) {
        guard let trip = timeline.runningTrip, trip.state == .detected else { return }
        record(.tripDetectedEnd, at: max(date, trip.start))
        let interval = DateInterval(start: trip.start, end: max(trip.start, date))
        let legs = timeline.segments(overlapping: interval, now: now)
            .filter { $0.source == .track && $0.state == .detected && !$0.isRunning }
            .map(\.id)
        let edits: [TimelineEdit] = [TimelineEdit.deleteTrip(trip.id)] + legs.map { TimelineEdit.delete($0) }
        apply(edits)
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
