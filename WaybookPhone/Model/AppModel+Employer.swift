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
            policies = PolicySet().withMinimumBreak(settings.minBreakMinutes)
            policyIssues = []
            return
        }
        let parsed = PolicySet.parse(text)
        policies = parsed.0.withMinimumBreak(settings.minBreakMinutes)
        policyIssues = parsed.1
    }

    /// What the week of `date` asks for: each day's target less what an absence (vacation,
    /// release day) credits; public holidays and weekends have no target.
    func weekTarget(containing date: Date) -> TimeInterval {
        calendar.days(in: calendar.weekInterval(containing: date)).map { day in
            let d = employerDay(day)
            return max(0, d.target - d.credited)
        }.reduce(0, +)
    }

    /// The first break rule's minimum (usually after 6 h): also the presumed lunch break.
    func minimumBreak(on day: DayKey) -> TimeInterval {
        policy(on: day).breaks.min { $0.after < $1.after }?.min ?? 30 * 60
    }

    /// Set in the app, over policy.yaml; nil goes back to the file's value.
    func setMinimumBreak(_ minutes: Int?) {
        settings.minBreakMinutes = minutes
        loadLocalPolicy()
        updatePresumedLunches()
    }

    /// Presumed lunch breaks nobody confirmed yet follow a new lunch time or minimum break.
    func updatePresumedLunches() {
        try? store.updateOverrides { overrides in
            for (id, seg) in overrides.segments where id.hasPrefix("lunch-") && seg.state == .detected {
                let day = calendar.dayKey(seg.start)
                var moved = seg
                moved.start = calendar.date(day, hour: settings.lunchStart / 60, minute: settings.lunchStart % 60)
                moved.end = moved.start.addingTimeInterval(minimumBreak(on: day))
                overrides.segments[id] = moved
            }
        }
        rebuild()
    }

    /// Recent days of work without a recorded break get one at lunch time, dashed until
    /// confirmed (SPEC 6.2). Each day only once, so a deleted one stays deleted.
    @discardableResult
    func presumeLunchBreaks() -> Bool {
        guard settings.presumeLunch, !isDemo else { return false }
        let offered = store.dayData.lunchOffered
        let firstRecorded = calendar.dayKey(store.events.map(\.date).min() ?? now)
        let oldest = calendar.adding(days: -14, to: today)
        var day = max(firstRecorded, oldest)
        var added: [String] = []
        while day <= today {
            if !offered.contains(day.description),
               let lunch = LunchBreak.proposal(day: day, timeline: timeline, startMinutes: settings.lunchStart,
                                               length: minimumBreak(on: day), calendar: calendar, now: now) {
                let current = timeline
                if (try? store.updateOverrides({ try $0.apply(.add(lunch), to: current, now: now) })) != nil {
                    added.append(day.description)
                }
            }
            day = calendar.adding(days: 1, to: day)
        }
        guard !added.isEmpty else { return false }
        let cutoff = calendar.adding(days: -60, to: today).description
        try? store.updateDayData { data in
            data.lunchOffered.formUnion(added)
            data.lunchOffered = data.lunchOffered.filter { $0 >= cutoff }
        }
        return true
    }

    /// Takes over policy.yaml from the backup folder or the NAS when it changed there.
    func reloadPolicyFromFolder() async {
        guard !isDemo, !backup.targets(model: self).isEmpty else { return }
        // An edit made in the app goes up first; the folder's copy is older then.
        if settings.policyUploadPending {
            await uploadPendingPolicy()
            return
        }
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

    /// What the editor starts from: the local copy, else the commented template.
    var policyText: String {
        (try? String(contentsOf: policyURL, encoding: .utf8)) ?? PolicySet.template
    }

    /// policy.yaml edited in the app: in use at once, then written to the backup folder,
    /// which stays where the PC and the next app start read it.
    func savePolicy(_ text: String) async {
        do {
            try text.write(to: policyURL, atomically: true, encoding: .utf8)
        } catch {
            message = String(localized: "Could not save policy.yaml: \(error.localizedDescription)")
            return
        }
        settings.policyLoadedAt = now
        settings.policyUploadPending = true
        loadLocalPolicy()
        updatePresumedLunches()
        await uploadPendingPolicy()
    }

    func uploadPendingPolicy() async {
        guard settings.policyUploadPending, !backup.targets(model: self).isEmpty,
              let text = try? String(contentsOf: policyURL, encoding: .utf8) else { return }
        do {
            _ = try await backup.writePolicy(text, model: self)
            settings.policyUploadPending = false
            settings.policyError = nil
        } catch {
            settings.policyError = String(localized: "policy.yaml is saved on this iPhone; the backup folder gets it once it can be reached (\(error.localizedDescription)).")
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

    /// Balances until yesterday: today isn't over yet. Hours moved to registered overtime
    /// leave at once, today's too, so the two always add up.
    var overtimeBalance: TimeInterval {
        guard let e = employer, today >= policies.balancesStart else {
            return policy(on: policies.balancesStart).overtimeStart
        }
        let d = employerDays[today]
        return e.overtimeAfter - ((d?.overtime ?? 0) + (d?.registered ?? 0))
    }

    /// "Angemeldete Überstunden": what was moved out of the overtime balance, today included.
    var registeredBalance: TimeInterval {
        guard let e = employer, today >= policies.balancesStart else { return 0 }
        return e.registeredAfter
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
