import QuickLook
import SwiftUI
import WaybookKit

/// Reports for any range (SPEC 8.4), and the monthly ones.
struct ReportsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var kind = ReportKind.employer
    @State private var period = Period.lastMonth
    @State private var from = Date()
    @State private var to = Date()
    @State private var files: [URL] = []
    @State private var preview: URL?

    enum Period: Hashable {
        case thisMonth, lastMonth, custom
    }

    var body: some View {
        Form {
            Section {
                Picker("Report", selection: $kind) {
                    Text("Employer").tag(ReportKind.employer)
                    Text("Real").tag(ReportKind.real)
                }
                .pickerStyle(.segmented)
                Picker("Period", selection: $period) {
                    Text("This month").tag(Period.thisMonth)
                    Text("Last month").tag(Period.lastMonth)
                    Text("Choose…").tag(Period.custom)
                }
                if period == .custom {
                    DatePicker("From", selection: $from, displayedComponents: .date)
                    DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
                }
            } footer: {
                Text(kind == .employer
                     ? LocalizedStringKey("The employer version only: start, end, breaks, kinds of time, trips and the overtime balance. No real times, no separate balance.")
                     : LocalizedStringKey("For you: real times, places, descriptions and both balances. Days with unconfirmed entries are marked."))
            }
            Section {
                Button("Create PDF and CSV", systemImage: "doc.badge.plus") { create() }
                ForEach(files, id: \.self) { url in
                    HStack {
                        Button {
                            preview = url
                        } label: {
                            Label(url.lastPathComponent, systemImage: url.pathExtension == "pdf" ? "doc.richtext" : "tablecells")
                        }
                        Spacer()
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            Section {
                Toggle("Create last month's reports on the 1st", isOn: $model.settings.monthlyReports)
                if let month = model.settings.lastReportMonth {
                    LabeledContent("Last created", value: month)
                }
            } footer: {
                Text("When you open Waybook on the 1st or later, both reports of last month are created and saved in Waybook/reports in your backup folder. If the month still has open items, the Inbox asks first.")
            }
        }
        .navigationTitle("Reports")
        .quickLookPreview($preview)
        .onAppear {
            let lastMonth = model.calendar.monthInterval(containing: model.calendar.monthInterval(containing: model.now).start.addingTimeInterval(-3600))
            from = lastMonth.start
            to = lastMonth.end.addingTimeInterval(-1)
        }
        .onChange(of: model.settings.monthlyReports) { _, _ in
            model.prompts.scheduleMonthlyReport()
        }
    }

    private func create() {
        let cal = model.calendar
        let range: (DayKey, DayKey)
        switch period {
        case .thisMonth:
            let m = cal.monthInterval(containing: model.now)
            range = (cal.dayKey(m.start), cal.dayKey(m.end.addingTimeInterval(-1)))
        case .lastMonth:
            let m = cal.monthInterval(containing: cal.monthInterval(containing: model.now).start.addingTimeInterval(-3600))
            range = (cal.dayKey(m.start), cal.dayKey(m.end.addingTimeInterval(-1)))
        case .custom:
            range = (cal.dayKey(from), cal.dayKey(max(from, to)))
        }
        do {
            files = try model.reports.create(kind, from: range.0, to: range.1, model: model)
        } catch {
            model.message = String(localized: "The reports could not be created: \(error.localizedDescription)")
        }
    }
}

/// Settings › Employer version: where the rules come from, problems in policy.yaml,
/// the remembered weekend choice, reports.
struct EmployerSettingsSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section {
            let p = model.policy(on: model.today)
            LabeledContent("Rules", value: rulesSource)
            LabeledContent("Week", value: "\(Fmt.duration(p.weeklyTarget)) h · \(Fmt.clock(p.windowStart))–\(Fmt.clock(p.windowEnd))")
            LabeledContent("Balances from", value: Fmt.day(model.calendar.date(model.policies.balancesStart, hour: 12)))
            LabeledContent("Absences", value: model.policies.absenceTypes.map(\.displayName).joined(separator: ", "))
            ForEach(Array(model.policyIssues.enumerated()), id: \.offset) { _, issue in
                Text("Line \(issue.line): \(issue.message)")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if let error = model.settings.policyError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            NavigationLink {
                PolicyFormView()
            } label: {
                Label("Edit rules", systemImage: "slider.horizontal.3")
            }
            NavigationLink {
                PolicyEditorView()
            } label: {
                Label("Edit policy.yaml", systemImage: "pencil")
            }
            if !model.backup.targets(model: model).isEmpty {
                Button("Read policy.yaml again", systemImage: "arrow.clockwise") { Task { await model.reloadPolicyFromFolder() } }
                Button("Put a policy.yaml template into the folder", systemImage: "doc.badge.plus") { Task { await model.writePolicyTemplate() } }
            }
            Picker("Weekend and holiday work", selection: Binding(get: { model.dayData.weekendDefault },
                                                                  set: { model.setWeekendDefault($0) })) {
                Text("Ask each time").tag(WeekendChoice?.none)
                ForEach(WeekendChoice.allCases, id: \.self) { choice in
                    Text(choice.title).tag(WeekendChoice?.some(choice))
                }
            }
            NavigationLink {
                ReportsView()
            } label: {
                Label("Reports", systemImage: "doc.text")
            }
        } header: {
            Text("Employer version")
        } footer: {
            Text("The rules come from Waybook/config/policy.yaml in your backup folder: edit it here or on the PC; the iPhone reads it when the app is opened. Without it the defaults apply (35 h week, 06:00–22:00, cap 10 h or 14 h on trips without driving, Niedersachsen holidays).")
        }
    }

    private var rulesSource: String {
        if model.isDemo { return String(localized: "Defaults (demo)") }
        guard FileManager.default.fileExists(atPath: model.policyURL.path) else { return String(localized: "Defaults") }
        if let date = model.settings.policyLoadedAt {
            return String(localized: "policy.yaml from \(Fmt.day(date))")
        }
        return "policy.yaml"
    }
}

/// The minimum break (over policy.yaml) and the presumed lunch break (SPEC 6.2).
struct BreakSettingsSection: View {
    @EnvironmentObject private var model: AppModel

    private var minutes: Int { Int(model.minimumBreak(on: model.today) / 60) }

    private var lunchTime: Binding<Date> {
        Binding(get: {
            let m = model.settings.lunchStart
            return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            model.settings.lunchStart = (c.hour ?? 12) * 60 + (c.minute ?? 0)
            model.updatePresumedLunches()
        })
    }

    var body: some View {
        Section {
            Stepper(value: Binding(get: { minutes }, set: { model.setMinimumBreak($0) }), in: 15...90, step: 5) {
                LabeledContent {
                    Text("\(Int(minutes)) min")
                } label: {
                    Text("Minimum break")
                }
            }
            if model.settings.minBreakMinutes != nil {
                Button("Use the value from policy.yaml", systemImage: "arrow.uturn.backward") { model.setMinimumBreak(nil) }
            }
            Toggle("Assume a lunch break", isOn: Binding(get: { model.settings.presumeLunch },
                                                         set: { model.settings.presumeLunch = $0; model.rebuild() }))
            if model.settings.presumeLunch {
                DatePicker("Lunch at", selection: lunchTime, displayedComponents: .hourAndMinute)
            }
        } header: {
            Text("Breaks")
        } footer: {
            Text("The minimum break counts from 6 h of work and replaces the first break rule of policy.yaml. On a day with at least 6 h of work and no recorded break, Waybook assumes a lunch break of that length; it stays dashed until you confirm it (swipe right), change or delete it.")
        }
    }
}
