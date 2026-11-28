import SwiftUI
import WaybookKit

/// Only what needs you: the monthly report, employer-version decisions, detected trips,
/// driver questions, new places, past days with detected entries, notes that failed.
struct InboxView: View {
    @EnvironmentObject private var model: AppModel
    @State private var openNote: Note?
    @State private var newPlace: Place?

    var body: some View {
        List {
            let failed = model.notes.filter { $0.transcriptState == .failed }
            if model.inboxCount == 0 {
                ContentUnavailableView("Nothing to review", systemImage: "checkmark.circle",
                                       description: Text("Detected entries from past days and notes that need you show up here."))
            }
            EmployerInboxSections()
            if !model.tripsToConfirm.isEmpty {
                Section("Business trips detected") {
                    ForEach(model.tripsToConfirm) { trip in
                        TripCard(trip: trip)
                    }
                }
            }
            if !model.carLegsToAnswer.isEmpty {
                Section("Did you drive yourself?") {
                    ForEach(model.carLegsToAnswer) { leg in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(Fmt.day(leg.start)), \(Fmt.span(leg, now: model.now))")
                                .font(.subheadline.weight(.semibold))
                            let km = Int((model.distance(of: leg) / 1000).rounded())
                            if km > 0 {
                                Text("Car · \(km) km").font(.caption).foregroundStyle(.secondary)
                            }
                            HStack {
                                Button("I drove") { model.answerDriver(for: leg, drove: true) }
                                    .buttonStyle(.borderedProminent)
                                Button("Passenger") { model.answerDriver(for: leg, drove: false) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
            if !model.spots.isEmpty {
                Section {
                    ForEach(model.spots) { spot in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(spot.town.map { String(localized: "near \($0)") } ?? String(localized: "Unnamed place"))
                                .font(.subheadline.weight(.semibold))
                            Text("\(spot.visits) visits · \(Fmt.duration(spot.total)) h")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack {
                                Button("Name it") {
                                    newPlace = Place(id: WaybookID.make(), name: "", kind: .workSite,
                                                     latitude: spot.lat, longitude: spot.lon)
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Not a place") { model.dismiss(spot: spot, forever: true) }
                                    .buttonStyle(.bordered)
                                Button("Ask later") { model.dismiss(spot: spot, forever: false) }
                                    .buttonStyle(.bordered)
                            }
                            .font(.caption)
                        }
                    }
                } header: {
                    Text("New places")
                } footer: {
                    Text("Places you keep coming back to. Named work sites start work automatically.")
                }
            }
            if !model.openDays.isEmpty {
                Section("Days to check") {
                    ForEach(model.openDays, id: \.self) { day in
                        let open = model.timeline.openItems(in: model.calendar.dayInterval(day), now: model.now)
                        NavigationLink {
                            DayView(day: day)
                        } label: {
                            HStack {
                                Text(Fmt.day(model.calendar.date(day, hour: 12)))
                                Spacer()
                                Chip(text: "\(open.count) detected", color: .orange, dashed: true)
                            }
                        }
                        .swipeActions {
                            Button("Confirm", systemImage: "checkmark") { model.apply([.confirm(open.map(\.id))]) }
                                .tint(.green)
                        }
                    }
                }
            }
            if !failed.isEmpty {
                Section("Notes") {
                    ForEach(failed) { note in
                        Button {
                            openNote = note
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                NoteRow(note: note)
                                if let reason = note.failureReason {
                                    Text(reason)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("Inbox")
        .sheet(item: $openNote) { note in
            NavigationStack { NoteDetail(note: note) }
        }
        .sheet(item: $newPlace) { place in
            NavigationStack { PlaceEditor(place: place) }
        }
    }
}

/// A detected trip: when, where to, how far; confirm as it is or open the day.
struct TripCard: View {
    @EnvironmentObject private var model: AppModel
    let trip: Trip

    var body: some View {
        let end = trip.end ?? model.now
        VStack(alignment: .leading, spacing: 6) {
            Text("\(Fmt.day(trip.start)), \(Fmt.time(trip.start))–\(Fmt.time(end))")
                .font(.subheadline.weight(.semibold))
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Confirm") { model.confirm(trip: trip) }
                    .buttonStyle(.borderedProminent)
                NavigationLink {
                    DayView(day: model.calendar.dayKey(trip.start))
                } label: {
                    Text("Check the day")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var summary: String {
        let interval = DateInterval(start: trip.start, end: trip.end ?? model.now)
        let segments = model.timeline.segments(overlapping: interval, now: model.now)
        let modes = segments.compactMap(\.transport).reduce(into: [TransportMode]()) { if !$0.contains($1) { $0.append($1) } }
        let km = Int((segments.filter { $0.kind == .travel }.map(model.distance(of:)).reduce(0, +) / 1000).rounded())
        var parts: [String] = []
        if let destination = model.destination(of: trip) { parts.append(destination) }
        if !modes.isEmpty { parts.append(modes.map(\.localizedName).joined(separator: ", ")) }
        if km > 0 { parts.append("\(km) km") }
        return parts.joined(separator: " · ")
    }
}
