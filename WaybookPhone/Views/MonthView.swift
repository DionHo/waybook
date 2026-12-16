import SwiftUI
import WaybookKit

/// Weeks to review, newest first.
struct MonthView: View {
    @EnvironmentObject private var model: AppModel

    private var weekStarts: [Date] {
        let current = model.calendar.weekInterval(containing: model.now).start
        return (0..<8).compactMap { model.calendar.calendar.date(byAdding: .weekOfYear, value: -$0, to: current) }
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    PlacesMapView()
                } label: {
                    Label("Places map", systemImage: "map")
                }
                NavigationLink {
                    TimeOffView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Time off", systemImage: "calendar")
                        if let next = model.nextTimeOff {
                            Text(verbatim: "\(model.policies.absenceType(next.typeID).displayName) · \(TimeOffFormat.dates(next, calendar: model.calendar))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                ForEach(weekStarts, id: \.self) { start in
                    let summary = model.timeline.weekSummary(containing: start.addingTimeInterval(3600),
                                                             calendar: model.calendar, now: model.now)
                    NavigationLink {
                        WeekReviewView(weekStart: start)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("Week \(summary.week)")
                                    .font(.headline)
                                Text("\(Fmt.day(summary.interval.start)) – \(Fmt.day(summary.interval.end.addingTimeInterval(-1)))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text("\(Fmt.duration(summary.totals.active)) h")
                                    .font(.body.monospacedDigit())
                                if summary.openItems > 0 {
                                    Text("\(summary.openItems) open")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
            } footer: {
                Text("Open entries were detected automatically and are waiting for a look. Confirming a week accepts them.")
            }
        }
        .navigationTitle("Weeks")
    }
}

struct WeekReviewView: View {
    @EnvironmentObject private var model: AppModel
    let weekStart: Date

    var body: some View {
        let summary = model.timeline.weekSummary(containing: weekStart.addingTimeInterval(3600),
                                                 calendar: model.calendar, now: model.now)
        List {
            Section {
                ForEach(summary.days) { day in
                    NavigationLink {
                        DayView(day: day.day)
                    } label: {
                        DaySummaryRow(day: day)
                    }
                }
            }
            let employer = summary.days.map { model.employerDay($0.day) }
            let finished = employer.filter { $0.day < model.today }
            Section {
                LabeledContent("Worked", value: "\(Fmt.duration(summary.totals.active)) h")
                LabeledContent("Reported", value: "\(Fmt.duration(employer.map(\.reported).reduce(0, +))) h")
                LabeledContent("Target", value: "\(Fmt.duration(finished.map { $0.target - $0.credited }.reduce(0, +))) h")
                LabeledContent("Overtime", value: "\(Fmt.signed(finished.map(\.overtime).reduce(0, +))) h")
                let registered = employer.map(\.registered).reduce(0, +)
                if registered != 0 {
                    LabeledContent("Registered overtime", value: "\(Fmt.signed(registered)) h")
                }
                LabeledContent("Not reported", value: "\(Fmt.signed(finished.map(\.toSeparate).reduce(0, +))) h")
            } footer: {
                Text("Reported is the employer version. Target and overtime count finished days; vacation and sick days are already taken off the target.")
            }
            let proposals = finished.filter { $0.drawDownProposed > 0 }
            if !proposals.isEmpty {
                Section("Take hours out of the separate balance") {
                    ForEach(proposals, id: \.day) { e in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Fmt.day(model.calendar.date(e.day, hour: 12)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            DrawDownRow(day: e)
                        }
                    }
                }
            }
            Section {
                Button {
                    model.confirmWeek(containing: weekStart.addingTimeInterval(3600))
                } label: {
                    Label(summary.openItems == 0 ? "Week confirmed" : "Confirm week (\(summary.openItems) open)",
                          systemImage: "checkmark.seal.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(summary.openItems == 0)
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Week \(summary.week)")
    }
}

struct DaySummaryRow: View {
    let day: DaySummary
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack {
            Text(Fmt.day(model.calendar.date(day.day, hour: 12)))
                .frame(width: 96, alignment: .leading)
            Text(Fmt.duration(day.totals.active))
                .font(.body.monospacedDigit().weight(.semibold))
            Spacer()
            HStack(spacing: 4) {
                let e = model.employerDay(day.day)
                if let absence = e.absence {
                    Chip(text: LocalizedStringKey(model.policies.absenceType(absence).displayName), color: .teal)
                }
                if e.holiday != nil { Chip(text: "holiday", color: .purple) }
                if e.needsDecision { Chip(text: "choose", color: .purple, dashed: true) }
                if day.isTrip { Chip(text: "trip", color: .orange) }
                if day.isHomeOffice { Chip(text: "home office", color: .blue) }
                if day.isWeekend && day.totals.active > 0 { Chip(text: "weekend", color: .purple) }
                if day.openItems > 0 {
                    Chip(text: "\(day.openItems) open", color: .orange, dashed: true)
                } else if day.totals.active > 0 {
                    Chip(text: "confirmed", color: .green)
                }
            }
        }
    }
}

struct Chip: View {
    let text: LocalizedStringKey
    let color: Color
    var dashed = false

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background {
                let shape = Capsule()
                if dashed {
                    shape.strokeBorder(color, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                } else {
                    shape.fill(color.opacity(0.15))
                }
            }
    }
}

/// Any day, with navigation to the neighbouring days.
struct DayView: View {
    @EnvironmentObject private var model: AppModel
    @State var day: DayKey
    @State private var adding = false
    /// Real or employer version; screenshots start with the employer one via -WaybookEmployer.
    @AppStorage("employerView") private var employerView = ProcessInfo.processInfo.arguments.contains("-WaybookEmployer")

    var body: some View {
        let totals = model.totals(on: day)
        let employer = model.employerDay(day)
        List {
            Section {
                Picker("Version", selection: $employerView) {
                    Text("Real").tag(false)
                    Text("Employer").tag(true)
                }
                .pickerStyle(.segmented)
                EmployerSummary(day: day)
                HStack(spacing: 10) {
                    if employerView {
                        TotalTile(title: "Work", value: employer.work, color: SegmentKind.work.color)
                        TotalTile(title: "Travel", value: employer.travel, color: SegmentKind.travel.color)
                        TotalTile(title: "Break", value: employer.breaks, color: SegmentKind.break.color)
                    } else {
                        TotalTile(title: "Work", value: totals.work, color: SegmentKind.work.color)
                        TotalTile(title: "Travel", value: totals.travel, color: SegmentKind.travel.color)
                        TotalTile(title: "Break", value: totals.breaks, color: SegmentKind.break.color)
                    }
                }
                ForEach(model.timeline.trips.filter { trip in
                    let di = model.calendar.dayInterval(day)
                    return trip.start < di.end && (trip.end ?? model.now) > di.start
                }) { trip in
                    HStack {
                        Label(trip.state == .detected ? "Business trip · detected" : "Business trip", systemImage: "car.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        if trip.state == .detected && trip.end != nil {
                            Button("Confirm") { model.confirm(trip: trip) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
            let track = model.track(on: day)
            if track.count >= 2 {
                Section {
                    TrackMap(points: track, places: model.places)
                        .frame(height: 220)
                        .listRowInsets(EdgeInsets())
                }
            }
            if employerView {
                EmployerEntriesSection(day: day)
            } else {
                DayEntriesSection(day: day)
            }
            DayDecisionsSection(day: day)
            Section {
                Button("Add entry", systemImage: "plus") { adding = true }
                let open = model.timeline.openItems(in: model.calendar.dayInterval(day), now: model.now)
                if !open.isEmpty {
                    Button("Confirm day (\(open.count))", systemImage: "checkmark") {
                        model.apply([.confirm(open.map(\.id))])
                    }
                }
            }
        }
        .navigationTitle(Fmt.day(model.calendar.date(day, hour: 12)))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Previous day", systemImage: "chevron.left") { day = model.calendar.adding(days: -1, to: day) }
                Button("Next day", systemImage: "chevron.right") { day = model.calendar.adding(days: 1, to: day) }
                    .disabled(day >= model.today)
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack { SegmentEditor(newOn: day, calendar: model.calendar) }
        }
    }
}
