import SwiftUI
import WaybookKit

/// Planned time off (SPEC 9.2): vacation and other absences entered ahead, as ranges.
struct TimeOffView: View {
    @EnvironmentObject private var model: AppModel
    /// Opens the first planned range at once (screenshots).
    var openFirst = false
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
        .onAppear {
            if openFirst, editing == nil, let range = upcoming.first { editing = TimeOffTarget(range: range) }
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
        dates(first: range.first, last: range.last, calendar: calendar)
    }

    static func dates(first: DayKey, last: DayKey, calendar: WaybookCalendar) -> String {
        let from = calendar.date(first, hour: 12)
        guard last != first else { return from.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) }
        return (from..<calendar.date(last, hour: 12)).formatted(.interval.day().month(.wide).year())
    }
}

/// A new range of time off, or a change to one.
struct TimeOffSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let range: AbsenceRange?
    @State private var typeID = ""
    @State private var first: DayKey?
    @State private var last: DayKey?

    var body: some View {
        let cal = model.calendar
        let count = first.map { model.workdays(from: $0, to: last ?? $0).count } ?? 0
        Form {
            Picker("Kind", selection: $typeID) {
                ForEach(model.policies.absenceTypes) { type in
                    Text(verbatim: type.displayName).tag(type.id)
                }
            }
            Section {
                DayRangeCalendar(calendar: cal, today: model.today, first: $first, last: $last,
                                 isWorkday: { model.employerDay($0).isWorkday },
                                 isMarked: { model.dayData.absence($0) != nil })
            } footer: {
                Text("Tap the first day, then the last. Grey days are weekends and public holidays: they stay free.")
            }
            Section {
                if let first {
                    Text(verbatim: TimeOffFormat.dates(first: first, last: last ?? first, calendar: cal))
                }
                LabeledContent("Workdays", value: "\(count)")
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
                    guard let first else { return }
                    if let range {
                        model.replaceTimeOff(range, with: typeID, from: first, to: last ?? first)
                    } else {
                        model.setTimeOff(typeID, from: first, to: last ?? first)
                    }
                    dismiss()
                }
                .disabled(typeID.isEmpty || count == 0)
            }
        }
        .onAppear {
            if let range {
                typeID = range.typeID
                first = range.first
                last = range.last
            } else {
                typeID = model.vacationAbsenceType?.id ?? model.policies.absenceTypes.first?.id ?? ""
            }
        }
    }
}

/// A month to mark a range of days in: the first tap sets the start, the second the end (an
/// earlier day starts over). Days that aren't workdays are grey; a dot marks days that
/// already have an absence. Days after `latest` can't be chosen.
struct DayRangeCalendar: View {
    let calendar: WaybookCalendar
    let today: DayKey
    @Binding var first: DayKey?
    @Binding var last: DayKey?
    var latest: DayKey?
    var isWorkday: (DayKey) -> Bool = { _ in true }
    var isMarked: (DayKey) -> Bool = { _ in false }
    @State private var month: DayKey? = nil

    private struct Cell: Hashable {
        let index: Int
        let day: DayKey?
    }

    var body: some View {
        let shown = month ?? Self.monthStart(first ?? today)
        VStack(spacing: 6) {
            HStack {
                Button {
                    month = shift(shown, by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .padding(8)
                }
                .accessibilityLabel(Text("Previous month"))
                Spacer()
                Text(verbatim: calendar.date(shown, hour: 12).formatted(.dateTime.month(.wide).year()))
                    .font(.headline)
                Spacer()
                Button {
                    month = shift(shown, by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .padding(8)
                }
                .accessibilityLabel(Text("Next month"))
                .disabled(latest.map { shift(shown, by: 1) > $0 } ?? false)
            }
            .buttonStyle(.borderless)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(verbatim: symbol)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                ForEach(cells(shown), id: \.self) { cell in
                    if let day = cell.day {
                        dayCell(day)
                    } else {
                        Color.clear.frame(height: 38)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func dayCell(_ day: DayKey) -> some View {
        let end = last ?? first
        let inRange = first.map { day >= $0 && day <= (end ?? $0) } ?? false
        let isEdge = day == first || day == last
        let allowed = latest.map { day <= $0 } ?? true
        let color: Color = isEdge ? .white : (allowed && isWorkday(day) ? .primary : .secondary)
        return VStack(spacing: 1) {
            Text(verbatim: "\(day.day)")
                .font(.body.monospacedDigit())
                .fontWeight(day == today ? .bold : .regular)
            Circle()
                .fill(isMarked(day) ? (isEdge ? Color.white : Color.orange) : Color.clear)
                .frame(width: 4, height: 4)
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, minHeight: 38)
        .background {
            if inRange {
                RoundedRectangle(cornerRadius: 8)
                    .fill(isEdge ? Color.accentColor : Color.accentColor.opacity(0.2))
                    .padding(1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard allowed else { return }
            tap(day)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: calendar.date(day, hour: 12).formatted(.dateTime.weekday(.wide).day().month(.wide))))
        .accessibilityAddTraits(inRange ? [.isButton, .isSelected] : .isButton)
    }

    private func tap(_ day: DayKey) {
        if let f = first, last == nil, day >= f {
            last = day
        } else {
            first = day
            last = nil
        }
    }

    private static func monthStart(_ day: DayKey) -> DayKey { DayKey(year: day.year, month: day.month, day: 1) }

    private func shift(_ month: DayKey, by months: Int) -> DayKey {
        let date = calendar.calendar.date(byAdding: .month, value: months, to: calendar.date(month, hour: 12)) ?? calendar.date(month, hour: 12)
        return Self.monthStart(calendar.dayKey(date))
    }

    /// Blanks before the 1st so the weeks start on the calendar's first weekday, then the days.
    private func cells(_ month: DayKey) -> [Cell] {
        let date = calendar.date(month, hour: 12)
        let count = calendar.calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        let lead = (calendar.weekday(month) - calendar.calendar.firstWeekday + 7) % 7
        var out = (0..<lead).map { Cell(index: $0, day: nil) }
        for d in 1...count {
            out.append(Cell(index: lead + d - 1, day: DayKey(year: month.year, month: month.month, day: d)))
        }
        return out
    }

    /// "Mon" … in the app's language, starting on the calendar's first weekday.
    private var weekdaySymbols: [String] {
        let symbols = DateFormatter().shortStandaloneWeekdaySymbols ?? []
        guard symbols.count == 7 else { return [] }
        let start = calendar.calendar.firstWeekday - 1
        return Array(symbols[start...] + symbols[..<start])
    }
}
