import SwiftUI
import WaybookKit

/// Planned time off (SPEC 9.2): vacation and other absences entered ahead, as ranges.
struct TimeOffView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editing: TimeOffTarget?

    var body: some View {
        let yearStart = DayKey(year: model.today.year, month: 1, day: 1)
        let ranges = model.timeOffRanges(from: yearStart)
        let upcoming = ranges.filter { $0.last >= model.today }
        let earlier = ranges.filter { $0.last < model.today }
        List {
            Section {
                if upcoming.isEmpty {
                    Text("Nothing planned.")
                        .foregroundStyle(.secondary)
                }
                ForEach(upcoming) { range in
                    row(range)
                }
            } header: {
                Text("Planned")
            } footer: {
                Text("Weekends and public holidays stay free. On these days Waybook asks no home-office question and detects no business trips. Far from home it records your route, so a trip can still become a holiday afterwards.")
            }
            if let vacation = model.vacationAbsenceType {
                let taken = earlier.filter { $0.typeID == vacation.id }.map(\.days.count).reduce(0, +)
                    + upcoming.filter { $0.typeID == vacation.id }.flatMap(\.days).filter { $0 < model.today }.count
                let planned = upcoming.filter { $0.typeID == vacation.id }.flatMap(\.days).filter { $0 >= model.today }.count
                Section {
                    LabeledContent("Taken", value: "\(taken)")
                    LabeledContent("Planned", value: "\(planned)")
                } header: {
                    Text(verbatim: "\(vacation.displayName) \(model.today.year)")
                }
            }
            if !earlier.isEmpty {
                Section("Earlier this year") {
                    ForEach(earlier.reversed()) { range in
                        row(range)
                    }
                }
            }
        }
        .navigationTitle("Time off")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add time off", systemImage: "plus") { editing = TimeOffTarget(range: nil) }
            }
        }
        .sheet(item: $editing) { target in
            NavigationStack { TimeOffSheet(range: target.range) }
        }
    }

    private func row(_ range: AbsenceRange) -> some View {
        Button {
            editing = TimeOffTarget(range: range)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.policies.absenceType(range.typeID).displayName)
                    .font(.headline)
                Text(verbatim: TimeOffFormat.dates(range, calendar: model.calendar))
                    .font(.subheadline)
                Text(range.days.count == 1 ? String(localized: "1 workday") : String(localized: "\(Int(range.days.count)) workdays"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .tint(.primary)
        .swipeActions {
            Button("Delete", role: .destructive) { model.removeTimeOff(range) }
        }
    }
}

struct TimeOffTarget: Identifiable {
    var range: AbsenceRange?
    var id: String { range?.id ?? "new" }
}

enum TimeOffFormat {
    /// "21 December 2026 – 4 January 2027", or one day.
    static func dates(_ range: AbsenceRange, calendar: WaybookCalendar) -> String {
        let first = calendar.date(range.first, hour: 12)
        guard range.last != range.first else { return first.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) }
        let last = calendar.date(range.last, hour: 12)
        return (first..<last).formatted(.interval.day().month(.wide).year())
    }
}

/// A new range of time off, or a change to one.
struct TimeOffSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let range: AbsenceRange?
    @State private var typeID = ""
    @State private var first = Date()
    @State private var last = Date()

    var body: some View {
        let cal = model.calendar
        let firstDay = cal.dayKey(first), lastDay = cal.dayKey(max(first, last))
        let count = model.workdays(from: firstDay, to: lastDay).count
        Form {
            Picker("Kind", selection: $typeID) {
                ForEach(model.policies.absenceTypes) { type in
                    Text(verbatim: type.displayName).tag(type.id)
                }
            }
            DatePicker("First day", selection: $first, displayedComponents: .date)
            DatePicker("Last day", selection: $last, in: first..., displayedComponents: .date)
            Section {
                LabeledContent("Workdays", value: "\(count)")
            } footer: {
                Text("Only workdays get the absence; weekends and public holidays stay free.")
            }
            if let range {
                Section {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        model.removeTimeOff(range)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(range == nil ? String(localized: "Add time off") : String(localized: "Time off"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if let range {
                        model.replaceTimeOff(range, with: typeID, from: firstDay, to: lastDay)
                    } else {
                        model.setTimeOff(typeID, from: firstDay, to: lastDay)
                    }
                    dismiss()
                }
                .disabled(typeID.isEmpty || count == 0)
            }
        }
        .onAppear {
            if let range {
                typeID = range.typeID
                first = cal.date(range.first, hour: 12)
                last = cal.date(range.last, hour: 12)
            } else {
                typeID = model.vacationAbsenceType?.id ?? model.policies.absenceTypes.first?.id ?? ""
                first = cal.date(cal.adding(days: 1, to: model.today), hour: 12)
                last = first
            }
        }
    }
}
