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
            Section {
                LabeledContent("Worked", value: "\(Fmt.duration(summary.totals.active)) h")
                LabeledContent("Target", value: "\(Fmt.duration(model.settings.weeklyTarget)) h")
                let diff = summary.totals.active - model.settings.weeklyTarget
                LabeledContent(diff >= 0 ? "Overtime" : "Below target",
                               value: "\(diff >= 0 ? "+" : "−")\(Fmt.duration(abs(diff))) h")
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

    var body: some View {
        let totals = model.totals(on: day)
        List {
            Section {
                HStack(spacing: 10) {
                    TotalTile(title: "Work", value: totals.work, color: SegmentKind.work.color)
                    TotalTile(title: "Travel", value: totals.travel, color: SegmentKind.travel.color)
                    TotalTile(title: "Break", value: totals.breaks, color: SegmentKind.break.color)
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
            DayEntriesSection(day: day)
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
