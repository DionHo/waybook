import SwiftUI
import WaybookKit

/// The company rules as a form (SPEC 6.2), next to the text editor. Saves policy.yaml
/// written by `PolicyWriter`, through the same path as the text editor.
struct PolicyFormView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = PolicySet()
    @State private var original = PolicySet()
    @State private var loaded = false
    @State private var fileProblems = 0
    @State private var problems: [LogIssue] = []
    @State private var version = 0
    @State private var saving = false
    @State private var confirmDelete = false
    /// The file written anew, when it can't be changed in place; saved after asking.
    @State private var rewrite: String?

    var body: some View {
        Form {
            if fileProblems > 0 {
                Section {
                    Text("policy.yaml has problems; the form shows what could be read, and saving rewrites the file.")
                        .foregroundStyle(.orange)
                }
            }
            if !problems.isEmpty {
                Section("Problems") {
                    ForEach(Array(problems.enumerated()), id: \.offset) { _, issue in
                        Text("Line \(issue.line): \(issue.message)")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            versions
            if draft.policies.indices.contains(version) {
                PolicyFields(policy: $draft.policies[version])
            }
            Section {
                NavigationLink {
                    AbsenceKindsEditor(kinds: $draft.absenceTypes)
                } label: {
                    LabeledContent {
                        Text(verbatim: "\(draft.absenceTypes.count)")
                    } label: {
                        Text("Kinds of absence")
                    }
                }
            } footer: {
                Text("Saving changes only the lines of the values you changed; your comments and the layout of the file stay.")
            }
        }
        .navigationTitle("Rules")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(saving || draft == original)
            }
        }
        .onAppear(perform: load)
        .confirmationDialog("Write policy.yaml anew?", isPresented: Binding(get: { rewrite != nil },
                                                                            set: { if !$0 { rewrite = nil } }),
                            titleVisibility: .visible) {
            Button("Write anew", role: .destructive) {
                if let text = rewrite { store(text) }
                rewrite = nil
            }
        } message: {
            Text("Waybook can't change this file in place (its layout is unusual or it has problems). Saving writes it anew in Waybook's layout; comments in it are not kept.")
        }
        .confirmationDialog("Delete these rules?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                draft.policies.remove(at: version)
                version = max(0, version - 1)
            }
        }
    }

    @ViewBuilder
    private var versions: some View {
        Section {
            if draft.policies.count > 1 {
                Picker("Rules from", selection: $version) {
                    ForEach(draft.policies.indices, id: \.self) { i in
                        Text(Fmt.day(model.calendar.date(draft.policies[i].validFrom, hour: 12))).tag(i)
                    }
                }
                if draft.policies.indices.contains(version) {
                    DatePicker("Valid from", selection: validFrom, displayedComponents: .date)
                }
                Button("Delete these rules", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
            Button("New rules from a date", systemImage: "calendar.badge.plus") { addVersion() }
        } footer: {
            Text("When the company rules change from a date (e.g. a new weekly target), add new rules from that date; the days before keep the old ones.")
        }
    }

    private var validFrom: Binding<Date> {
        Binding(get: {
            guard draft.policies.indices.contains(version) else { return Date() }
            return model.calendar.date(draft.policies[version].validFrom, hour: 12)
        }, set: { date in
            guard draft.policies.indices.contains(version) else { return }
            draft.policies[version].validFrom = model.calendar.dayKey(date)
        })
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let parsed = PolicySet.parse(model.policyText)
        draft = parsed.0
        original = parsed.0
        fileProblems = parsed.1.count
        version = draft.policies.lastIndex { $0.validFrom <= model.today } ?? 0
    }

    private func addVersion() {
        var copy = draft.policies.indices.contains(version) ? draft.policies[version] : Policy()
        copy.validFrom = model.calendar.adding(days: 1, to: model.today)
        draft.policies.append(copy)
        version = draft.policies.count - 1
    }

    /// In place where possible (only changed lines, comments kept; `PolicyPatcher` reads its
    /// result back); otherwise written anew after asking. What can't be read isn't saved.
    private func save() {
        var set = draft
        set.policies.sort { $0.validFrom < $1.validFrom }
        if let patched = PolicyPatcher.patch(model.policyText, to: set) {
            problems = []
            store(patched)
            return
        }
        let text = PolicyWriter.write(set)
        problems = PolicySet.parse(text).1
        guard problems.isEmpty else { return }
        rewrite = text
    }

    private func store(_ text: String) {
        saving = true
        Task {
            await model.savePolicy(text)
            saving = false
            dismiss()
        }
    }
}

/// The fields of one version of the rules.
private struct PolicyFields: View {
    @Binding var policy: Policy

    /// ISO 3166-2 codes of the German states; the names are the same in German and English.
    private static let regions: [(String, String)] = [
        ("DE-BW", "Baden-Württemberg"), ("DE-BY", "Bayern"), ("DE-BE", "Berlin"), ("DE-BB", "Brandenburg"),
        ("DE-HB", "Bremen"), ("DE-HH", "Hamburg"), ("DE-HE", "Hessen"), ("DE-MV", "Mecklenburg-Vorpommern"),
        ("DE-NI", "Niedersachsen"), ("DE-NW", "Nordrhein-Westfalen"), ("DE-RP", "Rheinland-Pfalz"),
        ("DE-SL", "Saarland"), ("DE-SN", "Sachsen"), ("DE-ST", "Sachsen-Anhalt"), ("DE-SH", "Schleswig-Holstein"),
        ("DE-TH", "Thüringen"),
    ]

    private enum Travel: Hashable { case full, normalHours, passenger }

    var body: some View {
        Section("Week") {
            Stepper(value: hours(\.weeklyTarget), in: 0...60, step: 0.5) {
                LabeledContent {
                    Text("\(Fmt.duration(policy.weeklyTarget)) h")
                } label: {
                    Text("Target per week")
                }
            }
            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                Toggle(Calendar.current.standaloneWeekdaySymbols[day - 1], isOn: workday(day))
            }
        }
        Section("Public holidays") {
            Picker("Region", selection: $policy.publicHolidays) {
                Text("Nationwide only").tag("DE")
                ForEach(Self.regions, id: \.0) { region in
                    Text(verbatim: region.1).tag(region.0)
                }
                if policy.publicHolidays != "DE", !Self.regions.contains(where: { $0.0 == policy.publicHolidays }) {
                    Text(verbatim: policy.publicHolidays).tag(policy.publicHolidays)
                }
            }
        }
        Section {
            DatePicker("Reported from", selection: clock(\.windowStart), displayedComponents: .hourAndMinute)
            DatePicker("Reported until", selection: clock(\.windowEnd), displayedComponents: .hourAndMinute)
            Stepper(value: hours(\.dailyCap), in: 1...16, step: 0.5) {
                LabeledContent {
                    Text("\(Fmt.duration(policy.dailyCap)) h")
                } label: {
                    Text("Daily limit")
                }
            }
            Stepper(value: hours(\.tripCapWithoutDriving), in: 1...24, step: 0.5) {
                LabeledContent {
                    Text("\(Fmt.duration(policy.tripCapWithoutDriving)) h")
                } label: {
                    Text("On trips without own driving")
                }
            }
            Stepper(value: hours(\.minNightRest), in: 0...16, step: 0.5) {
                LabeledContent {
                    Text("\(Fmt.duration(policy.minNightRest)) h")
                } label: {
                    Text("Night rest")
                }
            }
        } header: {
            Text("Working day")
        } footer: {
            Text("Time outside the window is never reported; above the daily limit, work becomes a policy break.")
        }
        Section {
            ForEach(policy.breaks.indices, id: \.self) { i in
                VStack(alignment: .leading) {
                    Stepper(value: breakAfter(i), in: 0...16, step: 0.5) {
                        Text("From \(Fmt.duration(breakValue(i).after)) h of work")
                    }
                    Stepper(value: breakMinutes(i), in: 5...120, step: 5) {
                        Text("\(Int(breakValue(i).min / 60)) min")
                    }
                }
            }
            .onDelete { policy.breaks.remove(atOffsets: $0) }
            Button("Add a rule", systemImage: "plus") {
                let last = policy.breaks.max { $0.after < $1.after }
                policy.breaks.append((after: (last?.after ?? 3 * 3600) + 3 * 3600, min: (last?.min ?? 15 * 60) + 15 * 60))
            }
        } header: {
            Text("Breaks")
        } footer: {
            Text("In total at least this much break once the day's work exceeds the time. Settings › Breaks can replace the first rule.")
        }
        Section("Travel time") {
            Picker("Travel time", selection: travel) {
                Text("Counts fully").tag(Travel.full)
                Text("Only within normal hours").tag(Travel.normalHours)
                Text("As passenger with a factor").tag(Travel.passenger)
            }
            if case .withinNormalHours = policy.travelTime {
                DatePicker("Normal hours from", selection: clock(\.normalHoursStart), displayedComponents: .hourAndMinute)
                DatePicker("Normal hours until", selection: clock(\.normalHoursEnd), displayedComponents: .hourAndMinute)
            }
            if case .passiveFactor(let f) = policy.travelTime {
                Stepper(value: factor, in: 0...1, step: 0.05) {
                    LabeledContent {
                        Text("\(Int((f * 100).rounded())) %")
                    } label: {
                        Text("Passenger counts")
                    }
                }
            }
        }
        Section("Rounding") {
            Picker("Step", selection: $policy.roundingStep) {
                ForEach([1, 5, 6, 10, 15, 30], id: \.self) { m in
                    Text("\(Int(m)) min").tag(TimeInterval(m * 60))
                }
            }
            Picker("Direction", selection: $policy.rounding) {
                Text("Nearest").tag(Policy.Rounding.nearest)
                Text("In your favour").tag(Policy.Rounding.up)
                Text("Against you").tag(Policy.Rounding.down)
            }
        }
        Section("Policy break") {
            NavigationLink {
                PlacementEditor(placement: $policy.placement)
            } label: {
                Text("Where it goes")
            }
            Toggle("Keep out of calendar meetings", isOn: $policy.avoidMeetings)
        }
        Section {
            Picker("Take hours out", selection: $policy.drawDown) {
                Text("On home-office days").tag(Policy.DrawDownDays.homeOffice)
                Text("On any workday").tag(Policy.DrawDownDays.anyWorkday)
                Text("Never").tag(Policy.DrawDownDays.never)
            }
            DatePicker("Balances from", selection: balancesStart, displayedComponents: .date)
            Stepper(value: hours(\.overtimeStart), in: -200...500, step: 0.25) {
                LabeledContent {
                    Text(verbatim: Self.signed(policy.overtimeStart))
                } label: {
                    Text("Overtime at the start")
                }
            }
            Stepper(value: hours(\.separateStart), in: -200...500, step: 0.25) {
                LabeledContent {
                    Text(verbatim: Self.signed(policy.separateStart))
                } label: {
                    Text("Not reported at the start")
                }
            }
        } header: {
            Text("Balances")
        }
    }

    static func signed(_ t: TimeInterval) -> String {
        (t < 0 ? "−" : "+") + Fmt.duration(abs(t))
    }

    private func hours(_ kp: WritableKeyPath<Policy, TimeInterval>) -> Binding<Double> {
        Binding(get: { policy[keyPath: kp] / 3600 }, set: { policy[keyPath: kp] = $0 * 3600 })
    }

    private func clock(_ kp: WritableKeyPath<Policy, Int>) -> Binding<Date> {
        Binding(get: {
            let m = policy[keyPath: kp]
            return Calendar.current.date(bySettingHour: m / 60 % 24, minute: m % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            policy[keyPath: kp] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }

    /// At least one workday stays.
    private func workday(_ day: Int) -> Binding<Bool> {
        Binding(get: { policy.workdays.contains(day) }, set: { on in
            if on {
                policy.workdays.insert(day)
            } else if policy.workdays.count > 1 {
                policy.workdays.remove(day)
            }
        })
    }

    private func breakValue(_ i: Int) -> (after: TimeInterval, min: TimeInterval) {
        policy.breaks.indices.contains(i) ? policy.breaks[i] : (after: 0, min: 0)
    }

    private func breakAfter(_ i: Int) -> Binding<Double> {
        Binding(get: { breakValue(i).after / 3600 }, set: { value in
            guard policy.breaks.indices.contains(i) else { return }
            policy.breaks[i].after = value * 3600
        })
    }

    private func breakMinutes(_ i: Int) -> Binding<Double> {
        Binding(get: { breakValue(i).min / 60 }, set: { value in
            guard policy.breaks.indices.contains(i) else { return }
            policy.breaks[i].min = value * 60
        })
    }

    private var travel: Binding<Travel> {
        Binding(get: {
            switch policy.travelTime {
            case .full: return .full
            case .withinNormalHours: return .normalHours
            case .passiveFactor: return .passenger
            }
        }, set: { choice in
            switch choice {
            case .full: policy.travelTime = .full
            case .normalHours: policy.travelTime = .withinNormalHours
            case .passenger:
                if case .passiveFactor = policy.travelTime { return }
                policy.travelTime = .passiveFactor(0.5)
            }
        })
    }

    private var factor: Binding<Double> {
        Binding(get: {
            if case .passiveFactor(let f) = policy.travelTime { return f }
            return 0.5
        }, set: { policy.travelTime = .passiveFactor(min(1, max(0, $0))) })
    }

    private var balancesStart: Binding<Date> {
        let calendar = WaybookCalendar()
        return Binding(get: { calendar.date(policy.balancesStart, hour: 12) },
                       set: { policy.balancesStart = calendar.dayKey($0) })
    }
}

/// Which places the policy break may take, in order (SPEC 6.2 step 6).
private struct PlacementEditor: View {
    @Binding var placement: [Policy.Placement]

    static func title(_ p: Policy.Placement) -> LocalizedStringKey {
        switch p {
        case .beforeReturn: return "Before the return journey"
        case .longestStill: return "In the middle of the longest work stretch"
        case .afterRealBreak: return "After the longest real break"
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(placement, id: \.self) { p in
                    Text(Self.title(p))
                }
                .onMove { placement.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    // At least one place stays.
                    guard placement.count - offsets.count >= 1 else { return }
                    placement.remove(atOffsets: offsets)
                }
            } header: {
                Text("In this order")
            } footer: {
                Text("The first that fits wins; what's left goes at the end of the day.")
            }
            let unused = Policy.Placement.allCases.filter { !placement.contains($0) }
            if !unused.isEmpty {
                Section("Not used") {
                    ForEach(unused, id: \.self) { p in
                        Button {
                            placement.append(p)
                        } label: {
                            Label(Self.title(p), systemImage: "plus.circle")
                        }
                    }
                }
            }
        }
        .navigationTitle("Where it goes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}

/// The kinds of absence on offer, in order; ids stay, names can change.
private struct AbsenceKindsEditor: View {
    @Binding var kinds: [AbsenceType]

    var body: some View {
        List {
            Section {
                ForEach($kinds) { $kind in
                    VStack(alignment: .leading) {
                        TextField(kind.displayName, text: Binding(get: { kind.name ?? "" },
                                                                  set: { kind.name = $0.isEmpty ? nil : $0 }))
                        Toggle("Counts as the day's target", isOn: $kind.creditsTarget)
                            .font(.footnote)
                    }
                }
                .onMove { kinds.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    guard kinds.count - offsets.count >= 1 else { return }
                    kinds.remove(atOffsets: offsets)
                }
                Button("Add a kind", systemImage: "plus") {
                    kinds.append(AbsenceType(id: "kind" + WaybookID.make().prefix(6), name: String(localized: "New kind")))
                }
            } footer: {
                Text("Days keep their kind's id, so a renamed kind stays on them; a deleted one still shows on the days that have it.")
            }
        }
        .navigationTitle("Kinds of absence")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}
