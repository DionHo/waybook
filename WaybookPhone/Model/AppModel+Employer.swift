import Foundation
import WaybookKit

/// The employer version (SPEC 6): policy, per-day decisions, balances, monthly reports.
extension AppModel {
    /// The local copy of the folder's Waybook/config/policy.yaml.
    var policyURL: URL { store.directory.appendingPathComponent("policy.yaml") }

    var engine: EmployerEngine {
        EmployerEngine(policies: policies, dayData: dayData, calendar: calendar, holidays: holidays, meetings: meetings)
    }

    func policy(on day: DayKey) -> Policy { policies.policy(for: day) }

    /// Reads the local copy; without one the defaults apply.
    func loadLocalPolicy() {
        if isDemo {
            // The demo week lies before the real balance start; let the balances run from it.
            var p = Policy()
            p.balancesStart = DayKey(year: 2026, month: 11, day: 16)
            policies = PolicySet([p])
            policyIssues = []
            return
        }
        guard let text = try? String(contentsOf: policyURL, encoding: .utf8) else {
            policies = PolicySet()
            policyIssues = []
            return
        }
        let parsed = PolicySet.parse(text)
        policies = parsed.0
        policyIssues = parsed.1
    }

    /// Takes over policy.yaml from the backup folder or the NAS when it changed there.
    func reloadPolicyFromFolder() async {
        guard !isDemo, !backup.targets(model: self).isEmpty else { return }
        do {
            let text = try await backup.readPolicy(model: self)
            settings.policyError = nil
            guard let text else { return }
            let local = try? String(contentsOf: policyURL, encoding: .utf8)
            guard text != local else { return }
            try text.write(to: policyURL, atomically: true, encoding: .utf8)
            settings.policyLoadedAt = now
            loadLocalPolicy()
            refreshEmployer()
        } catch {
            settings.policyError = error.localizedDescription
        }
    }

    func writePolicyTemplate() async {
        do {
            if try await backup.writePolicyTemplate(model: self) {
                message = String(localized: "policy.yaml with the defaults is now in Waybook/config in your folder. Edit it on the PC.")
            } else {
                message = String(localized: "There already is a policy.yaml in Waybook/config. Waybook leaves it as it is.")
            }
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: - Employer version

    func refreshEmployer() {
        dayData = store.dayData
        meetings = meetingIntervals
        let first = min(policies.balancesStart, calendar.adding(days: -62, to: today))
        let result = engine.compute(from: first, to: today, timeline: timeline, now: now)
        employer = result
        employerDays = Dictionary(result.days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Days outside the computed range (future, long ago) are computed on their own.
    func employerDay(_ day: DayKey) -> EmployerDay {
        if let d = employerDays[day] { return d }
        return engine.day(day, timeline: timeline, now: now, separateBefore: 0, previousEnd: nil, isPast: day < today)
    }

    /// Balances until yesterday: today isn't over yet.
    var overtimeBalance: TimeInterval {
        guard let e = employer, today >= policies.balancesStart else {
            return policy(on: policies.balancesStart).overtimeStart
        }
        return e.overtimeAfter - (employerDays[today]?.overtime ?? 0)
    }

    var separateBalance: TimeInterval {
        guard let e = employer, today >= policies.balancesStart else {
            return policy(on: policies.balancesStart).separateStart
        }
        return e.separateAfter - (employerDays[today]?.toSeparate ?? 0)
    }

    private var pastDaysToReview: [EmployerDay] {
        (employer?.days ?? []).filter { $0.day < today && $0.day >= policies.balancesStart }.reversed()
    }

    /// Weekend and holiday work without a choice.
    var weekendDecisions: [EmployerDay] { pastDaysToReview.filter(\.needsDecision) }

    /// Draw-down proposals waiting for "Take" or "No" (A3).
    var drawDownProposals: [EmployerDay] { pastDaysToReview.filter(\.drawDownOpen) }

    /// Past workdays with neither work nor an absence.
    var unaccountedDays: [EmployerDay] { pastDaysToReview.filter { $0.flags.contains(.unaccounted) } }

    func updateDecision(on day: DayKey, _ change: (inout DayDecision) -> Void) {
        saveDayData { $0.update(day, change) }
    }

    func setAbsence(_ typeID: String?, on day: DayKey) {
        saveDayData { $0.setAbsence(typeID, for: day) }
    }

    func setAbsence(_ typeID: String?, on days: [DayKey]) {
        saveDayData { data in
            for day in days { data.setAbsence(typeID, for: day) }
        }
    }

    /// The configured kinds, plus the day's own if it is no longer configured.
    func absenceChoices(for day: DayKey) -> [AbsenceType] {
        var list = policies.absenceTypes
        if let id = dayData.absence(day), !list.contains(where: { $0.id == id }) {
            list.append(policies.absenceType(id))
        }
        return list
    }

    func setWeekendDefault(_ choice: WeekendChoice?) {
        saveDayData { $0.weekendDefault = choice }
    }

    private func saveDayData(_ change: (inout DayData) -> Void) {
        do {
            try store.updateDayData(change)
        } catch {
            message = "Could not save: \(error.localizedDescription)"
        }
        refreshEmployer()
    }

    // MARK: - Monthly reports

    static func monthKey(_ day: DayKey) -> String { String(format: "%04d-%02d", day.year, day.month) }

    /// The first day of last month, if its reports are due: monthly reports on, the month
    /// reaches the balance start, and they weren't created yet.
    var reportDue: DayKey? {
        guard settings.monthlyReports, !isDemo else { return nil }
        let thisMonth = calendar.monthInterval(containing: now)
        let lastMonth = calendar.monthInterval(containing: thisMonth.start.addingTimeInterval(-3600))
        let first = calendar.dayKey(lastMonth.start)
        guard calendar.dayKey(lastMonth.end.addingTimeInterval(-1)) >= policies.balancesStart,
              settings.lastReportMonth != Self.monthKey(first) else { return nil }
        return first
    }

    /// Created monthly reports the user hasn't shared or put aside yet.
    var reportReady: String? {
        guard let month = settings.lastReportMonth, settings.reportSharedMonth != month else { return nil }
        return month
    }

    /// Detected entries and open decisions in the month starting on `first`.
    func openItems(inMonth first: DayKey) -> Int {
        let interval = calendar.monthInterval(containing: calendar.date(first, hour: 12))
        let entries = timeline.openItems(in: interval, now: now).count
        let decisions = (employer?.days ?? []).filter {
            interval.contains(calendar.date($0.day, hour: 12)) && ($0.needsDecision || $0.drawDownOpen)
        }.count
        return entries + decisions
    }
}
