import SwiftUI
import WaybookKit

extension AbsenceType {
    /// The name from policy.yaml, or the translated name of a built-in kind.
    var displayName: String {
        if let name { return name }
        switch id {
        case "vacation": return String(localized: "Vacation")
        case "sick": return String(localized: "Sick")
        case "timeOff": return String(localized: "Overtime off")
        case "other": return String(localized: "Special leave")
        default: return id
        }
    }
}

extension Fmt {
    /// "+5:03", "−0:45".
    static func signed(_ t: TimeInterval) -> String {
        let minutes = Int((abs(t) / 60).rounded())
        let sign = minutes == 0 ? "" : (t < 0 ? "−" : "+")
        return sign + String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// "06:00" from minutes after midnight.
    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}

/// SPEC 6.3: one sentence that puts the real and the employer version side by side.
struct EmployerSummary: View {
    @EnvironmentObject private var model: AppModel
    let day: DayKey

    var body: some View {
        let e = model.employerDay(day)
        let p = model.policy(on: day)
        VStack(alignment: .leading, spacing: 6) {
            Text(sentence(e))
                .font(.subheadline)
            ForEach(Array(notes(e, policy: p).enumerated()), id: \.offset) { _, note in
                Label(note.0, systemImage: note.1)
                    .font(.caption)
                    .foregroundStyle(note.2 ? Color.orange : Color.secondary)
            }
        }
    }

    private func sentence(_ e: EmployerDay) -> String {
        let real = e.real.active
        if let id = e.absence {
            let absence = model.policies.absenceType(id)
            var s = absence.creditsTarget
                ? String(localized: "\(absence.displayName). Counts as \(Fmt.duration(e.credited)) h.")
                : String(localized: "\(absence.displayName). The target of \(Fmt.duration(e.target)) h comes from overtime.")
            if real > 0 {
                s += " " + String(localized: "The \(Fmt.duration(real)) h you worked go to the separate balance.")
            }
            return s
        }
        if e.needsDecision {
            return e.holiday.map { String(localized: "You worked \(Fmt.duration(real)) h on a public holiday (\($0)). Choose below how to report it.") }
                ?? String(localized: "You worked \(Fmt.duration(real)) h on a weekend. Choose below how to report it.")
        }
        if real == 0 {
            if let holiday = e.holiday { return holiday }
            if e.flags.contains(.unaccounted) { return String(localized: "Nothing recorded. Vacation, sick or a day off?") }
            return String(localized: "Nothing recorded.")
        }
        var s = String(localized: "You worked \(Fmt.duration(real)) h. Your employer sees \(Fmt.duration(e.reported)) h.")
        if e.toSeparate >= 60 {
            s += " " + String(localized: "\(Fmt.duration(e.toSeparate)) h go to the separate balance.")
        } else if e.toSeparate <= -60 {
            s += " " + String(localized: "\(Fmt.duration(-e.toSeparate)) h come from the separate balance.")
        }
        return s
    }

    /// (text, symbol, warning)
    private func notes(_ e: EmployerDay, policy p: Policy) -> [(String, String, Bool)] {
        var out: [(String, String, Bool)] = []
        let window = "\(Fmt.clock(p.windowStart))–\(Fmt.clock(p.windowEnd))"
        for flag in e.flags {
            switch flag {
            case .nightRest(let rest):
                out.append((String(localized: "Only \(Fmt.duration(max(0, rest))) h of rest since the day before (minimum \(Fmt.duration(p.minNightRest)) h)."),
                            "moon.zzz", true))
            case .clipped(let t):
                out.append((String(localized: "\(Fmt.duration(t)) h outside \(window) are never reported."), "clock.badge.xmark", false))
            case .capped(let cap):
                out.append((String(localized: "Capped at \(Fmt.duration(cap)) h."), "gauge.with.dots.needle.100percent", false))
            case .breaksAdded:
                out.append((String(localized: "Breaks extended to the legal minimum."), "cup.and.saucer", false))
            case .driverUnknown:
                out.append((String(localized: "A car leg has no driver answer yet; it counts as driving (lower cap)."), "car", true))
            case .weekendOrHoliday, .needsDecision, .absence, .unaccounted:
                break
            }
        }
        return out
    }
}

/// The employer version of a day, entry by entry.
struct EmployerEntriesSection: View {
    @EnvironmentObject private var model: AppModel
    let day: DayKey
    @State private var movingBreak: Date?

    var body: some View {
        let e = model.employerDay(day)
        let p = model.policy(on: day)
        Section {
            if e.segments.isEmpty {
                Text(e.absence == nil ? LocalizedStringKey("Nothing reported.") : LocalizedStringKey("Absent."))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(e.segments.enumerated()), id: \.offset) { _, seg in
                if seg.kind == .policyBreak {
                    Button {
                        movingBreak = seg.start
                    } label: {
                        EmployerSegmentRow(segment: seg, policy: p)
                    }
                    .buttonStyle(.plain)
                } else {
                    EmployerSegmentRow(segment: seg, policy: p)
                }
            }
        } header: {
            Text("Employer version")
        } footer: {
            if e.policyBreak > 0 {
                Text("Tap the policy break to move it. Only the employer report calls it a plain break.")
            }
        }
        .sheet(item: Binding(get: { movingBreak.map(BreakStart.init) }, set: { movingBreak = $0?.date })) { item in
            NavigationStack { PolicyBreakEditor(day: day, start: item.date) }
        }
    }
}

private struct BreakStart: Identifiable {
    let date: Date
    var id: Date { date }
}

struct EmployerSegmentRow: View {
    @EnvironmentObject private var model: AppModel
    let segment: EmployerSegment
    let policy: Policy

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(Fmt.time(segment.start))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 60, alignment: .leading)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                    Text("\(Fmt.time(segment.start))–\(Fmt.time(segment.end))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(Fmt.duration(segment.duration))
                    .font(.subheadline.monospacedDigit())
                    .strikethrough(segment.kind == .outsideWindow || segment.kind == .uncountedTravel)
            }
            .padding(8)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10)
                if segment.kind == .policyBreak || segment.kind == .outsideWindow {
                    shape.strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                } else {
                    shape.fill(color.opacity(0.14))
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var title: String {
        switch segment.kind {
        case .work:
            if segment.homeOffice { return String(localized: "Home office") }
            if let place = model.placeName(segment.placeID) { return String(localized: "Work · \(place)") }
            return String(localized: "Work")
        case .travel:
            if let mode = segment.transport { return String(localized: "Travel · \(mode.localizedName)") }
            return String(localized: "Travel")
        case .break: return String(localized: "Break")
        case .policyBreak: return String(localized: "Break (policy) · you worked")
        case .uncountedTravel: return String(localized: "Travel · not counted")
        case .drawDown: return String(localized: "From the separate balance")
        case .outsideWindow:
            return String(localized: "Outside \(Fmt.clock(policy.windowStart))–\(Fmt.clock(policy.windowEnd))")
        }
    }

    private var symbol: String {
        switch segment.kind {
        case .work: return segment.homeOffice ? "house.fill" : SegmentKind.work.symbol
        case .travel, .uncountedTravel: return segment.transport?.symbol ?? SegmentKind.travel.symbol
        case .break, .policyBreak: return SegmentKind.break.symbol
        case .drawDown: return "arrow.uturn.left.circle"
        case .outsideWindow: return "moon.fill"
        }
    }

    private var color: Color {
        switch segment.kind {
        case .work: return SegmentKind.work.color
        case .travel: return SegmentKind.travel.color
        case .break, .uncountedTravel, .outsideWindow: return .gray
        case .policyBreak: return .purple
        case .drawDown: return .teal
        }
    }
}

/// Moving the policy break: where it starts; its length stays.
struct PolicyBreakEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let day: DayKey
    @State private var start: Date

    init(day: DayKey, start: Date) {
        self.day = day
        _start = State(initialValue: start)
    }

    var body: some View {
        Form {
            Section {
                DatePicker("Starts at", selection: $start, displayedComponents: .hourAndMinute)
            } footer: {
                Text("The policy break covers time you worked, so that the day fits the rules. Put it where a break looks natural; it never covers time outside the day.")
            }
            if model.dayData.decision(day).paddingStart != nil {
                Section {
                    Button("Place it automatically again") {
                        model.updateDecision(on: day) { $0.paddingStart = nil }
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle("Policy break")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let chosen = start
                    model.updateDecision(on: day) { $0.paddingStart = chosen }
                    dismiss()
                }
            }
        }
    }
}

/// Weekend choice, draw-down proposal and absence of a day.
struct DayDecisionsSection: View {
    @EnvironmentObject private var model: AppModel
    let day: DayKey

    var body: some View {
        let e = model.employerDay(day)
        let isWeekendWork = e.flags.contains { if case .weekendOrHoliday = $0 { return true }; return false }
        Section {
            if isWeekendWork {
                WeekendChoicePicker(day: day)
            }
            if e.drawDownProposed > 0 {
                DrawDownRow(day: e)
            }
            Picker("Absence", selection: Binding(get: { model.dayData.absence(day) },
                                                 set: { model.setAbsence($0, on: day) })) {
                Text("No absence").tag(String?.none)
                ForEach(model.absenceChoices(for: day)) { type in
                    Text(verbatim: type.displayName).tag(String?.some(type.id))
                }
            }
        } header: {
            Text("For the employer")
        } footer: {
            if isWeekendWork {
                Text("Work on weekends and public holidays is only reported if you choose so.")
            } else {
                Text("Which kinds of absence there are, their names and whether they count as the day's target is set in policy.yaml.")
            }
        }
        Section {
            RegisteredOvertimeRow(day: e)
        } footer: {
            Text("Moved hours leave the overtime balance (flexitime) on this day and count as registered overtime. The employer version itself doesn't change.")
        }
    }
}

/// Hours of the day moved from the overtime balance to registered overtime ("Angemeldete
/// Überstunden"), in quarter hours like the employer times.
struct RegisteredOvertimeRow: View {
    @EnvironmentObject private var model: AppModel
    let day: EmployerDay

    var body: some View {
        let registered = day.registered
        Stepper(value: Binding(get: { registered / 3600 }, set: { hours in move(hours * 3600) }),
                in: 0...200, step: 0.25) {
            LabeledContent {
                Text("\(Fmt.duration(registered)) h")
            } label: {
                Text("Registered overtime")
            }
        }
        // The day's overtime before anything was moved.
        let earned = day.overtime + registered
        if earned >= 15 * 60, registered != earned {
            Button("Move all of the day's overtime (\(Fmt.duration(earned)) h)") { move(earned) }
        }
    }

    private func move(_ amount: TimeInterval) {
        model.updateDecision(on: day.day) { $0.registeredOvertime = amount > 0 ? amount : nil }
    }
}

struct WeekendChoicePicker: View {
    @EnvironmentObject private var model: AppModel
    let day: DayKey

    var body: some View {
        let own = model.dayData.decision(day).weekend
        let current = own ?? model.dayData.weekendDefault
        Picker("Weekend work", selection: Binding(get: { current },
                                                  set: { v in model.updateDecision(on: day) { $0.weekend = v } })) {
            Text("Choose…").tag(WeekendChoice?.none)
            ForEach(WeekendChoice.allCases, id: \.self) { choice in
                Text(choice.title).tag(WeekendChoice?.some(choice))
            }
        }
        if let own, own != model.dayData.weekendDefault {
            Button("Always do this on weekends and holidays") { model.setWeekendDefault(own) }
                .font(.footnote)
        }
    }
}

extension WeekendChoice {
    var title: LocalizedStringKey {
        switch self {
        case .reportAsIs: return "Report as is"
        case .toSeparate: return "Move to the separate balance"
        case .leaveOut: return "Leave out"
        }
    }
}

/// "Take 2:00 h from the separate balance?" with its answer (A3).
struct DrawDownRow: View {
    @EnvironmentObject private var model: AppModel
    let day: EmployerDay

    var body: some View {
        let answer = model.dayData.decision(day.day).drawDown
        VStack(alignment: .leading, spacing: 6) {
            Text("Take \(Fmt.duration(day.drawDownProposed)) h from the separate balance")
                .font(.subheadline.weight(.semibold))
            switch answer {
            case nil:
                HStack {
                    Button("Take") { model.updateDecision(on: day.day) { $0.drawDown = true } }
                        .buttonStyle(.borderedProminent)
                    Button("No") { model.updateDecision(on: day.day) { $0.drawDown = false } }
                        .buttonStyle(.bordered)
                }
            case let taken?:
                HStack {
                    Text(taken ? LocalizedStringKey("Taken: the day is reported up to its target.") : LocalizedStringKey("Not taken."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Undo") { model.updateDecision(on: day.day) { $0.drawDown = nil } }
                        .buttonStyle(.bordered)
                        .font(.caption)
                }
            }
        }
    }
}

/// Both balances (SPEC 6.3): the separate one against its goal 0, overtime with its sign.
struct BalancesCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Not reported yet: \(Fmt.signed(model.separateBalance)) h")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("goal 0")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("\(Fmt.signed(model.overtimeBalance)) h overtime")
                .font(.subheadline)
            if model.registeredBalance != 0 {
                Text("\(Fmt.signed(model.registeredBalance)) h registered overtime")
                    .font(.subheadline)
            }
            if let next = model.drawDownProposals.last {
                NavigationLink {
                    DayView(day: next.day)
                } label: {
                    Text("Proposal: take \(Fmt.duration(next.drawDownProposed)) h on \(Fmt.day(model.calendar.date(next.day, hour: 12)))")
                        .font(.caption)
                        .foregroundStyle(.teal)
                }
            }
            if model.today <= model.policies.balancesStart {
                Text("The balances start on \(Fmt.day(model.calendar.date(model.policies.balancesStart, hour: 12))).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Until yesterday.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Inbox sections for the employer version and the monthly report.
struct EmployerInboxSections: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let month = model.reportDue {
            Section("Monthly report") { ReportDueCard(first: month) }
        } else if let ready = model.reportReady {
            Section("Monthly report") { ReportReadyCard(month: ready) }
        }
        if !model.weekendDecisions.isEmpty {
            Section {
                ForEach(model.weekendDecisions, id: \.day) { e in
                    VStack(alignment: .leading, spacing: 6) {
                        NavigationLink {
                            DayView(day: e.day)
                        } label: {
                            Text(verbatim: weekendTitle(e))
                                .font(.subheadline.weight(.semibold))
                        }
                        HStack {
                            ForEach(WeekendChoice.allCases, id: \.self) { choice in
                                Button(choice.title) { model.updateDecision(on: e.day) { $0.weekend = choice } }
                                    .buttonStyle(.bordered)
                            }
                        }
                        .font(.caption)
                    }
                }
            } header: {
                Text("Weekend and holiday work")
            } footer: {
                Text("Until you choose, the hours go to the separate balance. A choice can be remembered for all such days on the day itself.")
            }
        }
        if !model.drawDownProposals.isEmpty {
            Section {
                ForEach(model.drawDownProposals, id: \.day) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Fmt.day(model.calendar.date(e.day, hour: 12)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        DrawDownRow(day: e)
                    }
                }
            } header: {
                Text("Not reported yet: \(Fmt.signed(model.separateBalance)) h")
            } footer: {
                Text("Fills home-office days up to the daily target from the separate balance, whose goal is 0.")
            }
        }
        if !model.unaccountedDays.isEmpty {
            Section("Workdays without entries") {
                ForEach(model.unaccountedDays, id: \.day) { e in
                    HStack {
                        NavigationLink {
                            DayView(day: e.day)
                        } label: {
                            Text(Fmt.day(model.calendar.date(e.day, hour: 12)))
                        }
                        Menu("Mark as") {
                            ForEach(model.policies.absenceTypes) { type in
                                Button(type.displayName) { model.setAbsence(type.id, on: e.day) }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

extension EmployerInboxSections {
    func weekendTitle(_ e: EmployerDay) -> String {
        var parts = [Fmt.day(model.calendar.date(e.day, hour: 12)), Fmt.duration(e.real.active) + " h"]
        if let holiday = e.holiday { parts.append(holiday) }
        return parts.joined(separator: " · ")
    }
}

struct ReportDueCard: View {
    @EnvironmentObject private var model: AppModel
    let first: DayKey

    var body: some View {
        let openItems = model.openItems(inMonth: first)
        let month = model.calendar.date(first, hour: 12).formatted(.dateTime.month(.wide).year())
        VStack(alignment: .leading, spacing: 6) {
            Text("Reports for \(month)")
                .font(.subheadline.weight(.semibold))
            if openItems > 0 {
                Text("\(openItems) open items in that month")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            HStack {
                if openItems > 0 {
                    NavigationLink {
                        MonthView()
                    } label: {
                        Text("Review first")
                    }
                    .buttonStyle(.bordered)
                }
                Button(openItems > 0 ? LocalizedStringKey("Create anyway") : LocalizedStringKey("Create")) { model.reports.createMonthly(first, model: model) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

struct ReportReadyCard: View {
    @EnvironmentObject private var model: AppModel
    let month: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The reports for \(month) are ready")
                .font(.subheadline.weight(.semibold))
            Text(model.settings.backupBookmark == nil ? LocalizedStringKey("Saved on this iPhone.") : LocalizedStringKey("Also saved in Waybook/reports in your folder."))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                if let pdf = model.reports.monthlyEmployerPDF(month: month, model: model) {
                    ShareLink(item: pdf) {
                        Label("Share employer report", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Done") { model.settings.reportSharedMonth = month }
                    .buttonStyle(.bordered)
            }
        }
    }
}
