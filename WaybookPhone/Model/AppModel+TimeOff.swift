import Foundation
import WaybookKit

/// Planned time off (SPEC 9.2): absences entered ahead for a range of days.
extension AppModel {
    /// Absences from `day` on, as ranges of one kind.
    func timeOffRanges(from day: DayKey) -> [AbsenceRange] {
        dayData.absenceRanges(from: day, calendar: calendar) { self.employerDay($0).isWorkday }
    }

    /// The workdays from `first` to `last`; weekends and public holidays stay free. At most a
    /// year, so a slip of the date picker can't mark years.
    func workdays(from first: DayKey, to last: DayKey) -> [DayKey] {
        var days: [DayKey] = []
        var day = first
        var steps = 0
        while day <= last, steps < 366 {
            if employerDay(day).isWorkday { days.append(day) }
            day = calendar.adding(days: 1, to: day)
            steps += 1
        }
        return days
    }

    func setTimeOff(_ typeID: String, from first: DayKey, to last: DayKey) {
        setAbsence(typeID, on: workdays(from: first, to: last))
        afterTimeOffChange()
    }

    func removeTimeOff(_ range: AbsenceRange) {
        setAbsence(nil, on: range.days)
        afterTimeOffChange()
    }

    func replaceTimeOff(_ range: AbsenceRange, with typeID: String, from first: DayKey, to last: DayKey) {
        setAbsence(nil, on: range.days)
        setTimeOff(typeID, from: first, to: last)
    }

    /// The morning question and the route recording depend on days off.
    private func afterTimeOffChange() {
        prompts.rescheduleHomeOffice()
        updateVacationTracking()
    }

    /// The next time off that hasn't ended, for the Today screen.
    var nextTimeOff: AbsenceRange? {
        timeOffRanges(from: today).first
    }
}
