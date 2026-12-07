import SwiftUI
import WaybookKit

/// Totals on top, then one row per thing you can start; the running one is highlighted
/// (choice W1 on the sketch page).
struct WatchRootView: View {
    @EnvironmentObject private var model: WatchModel
    @State private var showRunning = WatchRootView.startScreen == "running"
    @State private var confirmHoliday = false

    private static var startScreen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-WaybookScreen"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                List {
                    header
                    if let current = model.status.current {
                        Button { showRunning = true } label: { RunningRow(segment: current) }
                            .listRowBackground(RoundedRectangle(cornerRadius: 14).fill(current.kind.color.opacity(0.35)))
                    }
                    startRows
                    DictateButton()
                    holidaySection
                    Section {
                        Toggle("Track without iPhone", isOn: Binding(get: { model.trackWithoutPhone },
                                                                     set: { model.trackWithoutPhone = $0 }))
                    } footer: {
                        Text("Coarse GPS while working, travelling or on holiday and the iPhone is away. Uses battery.")
                    }
                }
            }
            .navigationTitle("Waybook")
            .sheet(isPresented: $showRunning) { RunningSheet() }
            .sheet(isPresented: $model.showDictation) { DictationView() }
            .sheet(isPresented: $model.showStopPrompt) { StopPromptView() }
        }
    }

    /// Holiday mode (SPEC 9): dictations in between become the diary on the iPhone.
    @ViewBuilder
    private var holidaySection: some View {
        if let since = model.status.vacationSince {
            Section {
                Button { confirmHoliday = true } label: {
                    Label("End holiday", systemImage: "flag.checkered")
                }
            } header: {
                Text("On holiday since \(Fmt.day(since))")
            }
            .confirmationDialog("End the holiday?", isPresented: $confirmHoliday) {
                Button("End holiday") { model.record(.vacationEnd) }
            }
        } else {
            Button { confirmHoliday = true } label: {
                Label("Start holiday", systemImage: "sun.horizon")
            }
            .confirmationDialog("Start holiday mode?", isPresented: $confirmHoliday) {
                Button("Start holiday") { model.record(.vacationStart) }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Today \(Fmt.duration(model.status.today(at: model.now))) · Week \(Fmt.duration(model.status.week(at: model.now)))")
                .font(.footnote.monospacedDigit())
            if !model.phoneReachable && !model.journal.isDemo {
                Label("Phone not nearby · recording on watch", systemImage: "iphone.slash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if model.status.hasUnsyncedEvents && !model.journal.isDemo {
                Label("Syncing with iPhone…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private var startRows: some View {
        let running = model.status.current
        if model.status.tripActive {
            if running?.kind != .travel {
                Button { model.record(.startTravel) } label: { Label("Travel", systemImage: "car.fill") }
            }
            if running?.kind != .work {
                WorkStartRow(title: "Work at destination")
            }
            Button { model.record(.endTrip) } label: { Label("End trip", systemImage: "flag.checkered") }
        } else {
            if running?.kind != .work || running?.isHomeOffice == true {
                WorkStartRow(title: "Work")
            }
            if running?.isHomeOffice != true {
                Button { model.record(.startHomeOffice) } label: { Label("Home office", systemImage: "house.fill") }
            }
            Button { model.record(.startTrip) } label: { Label("Business trip", systemImage: "car.fill") }
        }
    }
}

/// "Work": straight away with one workplace, otherwise pick where.
struct WorkStartRow: View {
    @EnvironmentObject private var model: WatchModel
    let title: LocalizedStringKey

    var body: some View {
        if model.workplaces.count > 1 {
            NavigationLink {
                List {
                    ForEach(model.workplaces) { place in
                        Button(place.name) { model.record(.startWork, placeID: place.id) }
                    }
                    Button("Without a place") { model.record(.startWork) }
                }
                .navigationTitle(title)
            } label: {
                Label(title, systemImage: "briefcase.fill")
            }
        } else {
            Button {
                model.record(.startWork, placeID: model.workplaces.first?.id)
            } label: {
                Label(title, systemImage: "briefcase.fill")
            }
        }
    }
}

struct RunningRow: View {
    @EnvironmentObject private var model: WatchModel
    let segment: Segment

    var body: some View {
        HStack {
            Image(systemName: segment.kind.symbol)
            Text(model.title(for: segment))
                .lineLimit(2)
            Spacer(minLength: 4)
            Text(Fmt.duration(segment.duration(now: model.now)))
                .font(.body.monospacedDigit().weight(.semibold))
        }
    }
}

/// What can be done with the running entry.
struct RunningSheet: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let current = model.status.current {
                    Text(model.title(for: current))
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text("since \(Fmt.time(current.start))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if current.kind == .break {
                        Button { act(.resume) } label: { Label("Resume", systemImage: "play.fill") }
                    } else {
                        Button { act(.pause) } label: { Label("Pause", systemImage: "pause.fill") }
                    }
                    Button(role: .destructive) { act(.stop) } label: { Label("Stop", systemImage: "stop.fill") }
                    DictateButton { dismiss() }
                } else {
                    Text("Nothing running")
                }
            }
        }
    }

    private func act(_ kind: EventKind) {
        dismiss()
        model.record(kind)
    }
}

/// Right after stopping on the watch (choice W3: ask when work ends).
struct StopPromptView: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("What did you work on today?")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                DictateButton { dismiss() }
                    .tint(.blue)
                Button("Later") { dismiss() }
            }
        }
    }
}

/// Opened by a prompt, a complication or the widget: watchOS lets only a tap open its text
/// input, so this sheet offers the button (as pokit-watch does).
struct DictationView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("What are you working on?")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                DictateButton { dismiss() }
                    .tint(.blue)
                Button("Later") { dismiss() }
            }
        }
    }
}

/// The watch's own text input (dictation, scribble or keyboard; owner's choice, 2026-12-07,
/// as in pokit-watch): the text is there at once, kept as a note and sent to the iPhone.
/// The language is picked in the input screen; watchOS remembers it for the app.
struct DictateButton: View {
    @EnvironmentObject private var model: WatchModel
    /// Called after a note was kept, e.g. to close the sheet the button sits in.
    var done: () -> Void = {}

    var body: some View {
        TextFieldLink(
            prompt: Text("What are you working on?"),
            label: {
                Label("Dictate", systemImage: "mic.fill")
            },
            onSubmit: { text in
                model.saveTextNote(text)
                // Let the input screen close first; closing both at once can drop one.
                let done = done
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    done()
                }
            }
        )
    }
}
