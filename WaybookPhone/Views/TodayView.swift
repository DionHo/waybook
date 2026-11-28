import SwiftUI
import WaybookKit

struct TodayView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            List {
                if let vacation = model.runningVacation {
                    Section {
                        HolidayCard(vacation: vacation)
                    }
                }
                Section {
                    summary
                    StatusCard()
                }
                Section {
                    BalancesCard()
                }
                let track = model.track(on: model.today)
                if track.count >= 2 {
                    Section {
                        TrackMap(points: track, places: model.places)
                            .frame(height: 200)
                            .listRowInsets(EdgeInsets())
                    }
                }
                DayEntriesSection(day: model.today)
                if model.runningVacation == nil {
                    HolidayStartSection()
                }
            }
        }
        .navigationTitle("Today")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.showDictation = true
                } label: {
                    Label("Dictate", systemImage: "mic.fill")
                }
            }
        }
    }

    private var summary: some View {
        let totals = model.totals(on: model.today)
        let week = model.timeline.totals(in: model.calendar.weekInterval(containing: model.now), now: model.now)
        return VStack(alignment: .leading, spacing: 10) {
            Text("You worked \(Fmt.duration(totals.active)) h today.")
                .font(.title3.weight(.semibold))
            HStack(spacing: 10) {
                TotalTile(title: "Work", value: totals.work, color: SegmentKind.work.color)
                TotalTile(title: "Travel", value: totals.travel, color: SegmentKind.travel.color)
                TotalTile(title: "Break", value: totals.breaks, color: SegmentKind.break.color)
            }
            Text("Week \(Fmt.duration(week.active)) of \(Fmt.duration(model.policy(on: model.today).weeklyTarget)) h")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct TotalTile: View {
    let title: LocalizedStringKey
    let value: TimeInterval
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Fmt.duration(value))
                .font(.headline.monospacedDigit())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// What is running now, with the actions that make sense from there.
struct StatusCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let running = model.timeline.running {
                HStack {
                    Image(systemName: running.kind.symbol)
                        .foregroundStyle(running.kind.color)
                    VStack(alignment: .leading) {
                        Text(title(for: running))
                            .font(.headline)
                        Text("since \(Fmt.time(running.start)) · \(Fmt.duration(running.duration(now: model.now)))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    if running.kind == .break {
                        Button("Resume", systemImage: "play.fill") { model.record(.resume) }
                    } else {
                        Button("Pause", systemImage: "pause.fill") { model.record(.pause) }
                    }
                    Button("Stop", systemImage: "stop.fill", role: .destructive) { model.record(.stop) }
                }
                .buttonStyle(.bordered)
            } else {
                Text(model.timeline.runningTrip == nil ? LocalizedStringKey("Not working") : LocalizedStringKey("On a business trip"))
                    .font(.headline)
            }
            startButtons
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var startButtons: some View {
        if model.timeline.runningTrip != nil {
            HStack {
                if model.timeline.running?.kind != .travel {
                    Button("Travel", systemImage: "car.fill") { model.record(.startTravel) }
                }
                startWorkMenu
                Button("End trip", systemImage: "flag.checkered") { model.record(.endTrip) }
            }
            .buttonStyle(.bordered)
        } else if model.timeline.running == nil {
            HStack {
                startWorkMenu
                Button("Home office", systemImage: "house.fill") { model.record(.startHomeOffice) }
                Button("Trip", systemImage: "car.fill") { model.record(.startTrip) }
            }
            .buttonStyle(.bordered)
        }
    }

    private var startWorkMenu: some View {
        Menu {
            ForEach(model.workplaces) { place in
                Button(place.name) { model.record(.startWork, placeID: place.id) }
            }
            Button("Without a place") { model.record(.startWork) }
        } label: {
            Label("Work", systemImage: "briefcase.fill")
        }
    }

    private func title(for seg: Segment) -> String {
        let kind: String
        switch seg.kind {
        case .work: kind = seg.isHomeOffice ? String(localized: "Home office") : String(localized: "Working")
        case .travel: kind = String(localized: "Travelling")
        case .break: kind = String(localized: "On a break")
        case .private: kind = String(localized: "Private")
        }
        if seg.isHomeOffice { return kind }
        if let place = model.placeName(seg.placeID) { return "\(kind) · \(place)" }
        return kind
    }
}
