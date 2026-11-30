import EventKit
import EventKitUI
import SwiftUI
import WaybookKit

/// Meetings from the iPhone's calendars (SPEC 7.2): access, which calendars, and today's
/// meetings as a check of what the (work) calendar shares.
struct CalendarSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var status = EKEventStore.authorizationStatus(for: .event)
    @State private var choosing = false
    @State private var today: [CalendarMeeting] = []

    var body: some View {
        Form {
            Section {
                switch status {
                case .fullAccess:
                    Button("Choose calendars", systemImage: "calendar") { choosing = true }
                    ForEach(model.calendars.calendars(model.settings.calendarIDs), id: \.calendarIdentifier) { cal in
                        LabeledContent {
                            Text(verbatim: cal.source?.title ?? "")
                        } label: {
                            Label {
                                Text(verbatim: cal.title)
                            } icon: {
                                Image(systemName: "circle.fill")
                                    .foregroundStyle(Color(cgColor: cal.cgColor))
                            }
                        }
                    }
                case .notDetermined:
                    Button("Allow access to calendars", systemImage: "calendar.badge.checkmark") {
                        Task {
                            _ = await model.calendars.requestAccess()
                            status = model.calendars.status
                            if status == .fullAccess { choosing = true }
                        }
                    }
                case .restricted:
                    Text("Calendar access is restricted on this iPhone, for example by your company's device management.")
                        .foregroundStyle(.secondary)
                default:
                    Text("Waybook may not read your calendars. Allow full access in Settings › Apps › Waybook › Calendars.")
                        .foregroundStyle(.secondary)
                    Button("Open Settings", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            } footer: {
                Text("Meetings of the chosen calendars become descriptions of your work time once they are over, as from the PC's calendar, and policy breaks are placed around them. Waybook only reads the calendar; the meetings go only into your own backups and work log.")
            }
            if status == .fullAccess && !model.settings.calendarIDs.isEmpty {
                Section {
                    if today.isEmpty {
                        Text("No meetings today.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(today) { m in
                        LabeledContent {
                            Text(verbatim: "\(Fmt.time(m.start))–\(Fmt.time(m.end))")
                                .monospacedDigit()
                        } label: {
                            if m.title.trimmingCharacters(in: .whitespaces).isEmpty {
                                Text("No title")
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(verbatim: m.title)
                            }
                        }
                    }
                } header: {
                    Text("Today")
                } footer: {
                    Text("If titles are missing or only say busy, your company shares only the times. Policy breaks still stay out of those meetings.")
                }
            }
        }
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: refresh)
        .sheet(isPresented: $choosing) {
            CalendarChooser(store: model.calendars.store, selected: model.settings.calendarIDs) { ids in
                if let ids { model.setCalendars(ids) }
                choosing = false
                refresh()
            }
            .ignoresSafeArea()
        }
    }

    private func refresh() {
        status = model.calendars.status
        today = status == .fullAccess ? model.meetingsToday() : []
    }
}

/// EventKit's own calendar picker; reports the chosen identifiers, or nil when cancelled.
struct CalendarChooser: UIViewControllerRepresentable {
    let store: EKEventStore
    let selected: [String]
    let done: ([String]?) -> Void

    func makeUIViewController(context: Context) -> UINavigationController {
        let chooser = EKCalendarChooser(selectionStyle: .multiple, displayStyle: .allCalendars, entityType: .event,
                                        eventStore: store)
        chooser.selectedCalendars = Set(selected.compactMap { store.calendar(withIdentifier: $0) })
        chooser.showsDoneButton = true
        chooser.showsCancelButton = true
        chooser.delegate = context.coordinator
        return UINavigationController(rootViewController: chooser)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {
        context.coordinator.done = done
    }

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, EKCalendarChooserDelegate {
        var done: ([String]?) -> Void

        init(done: @escaping ([String]?) -> Void) {
            self.done = done
        }

        func calendarChooserDidFinish(_ calendarChooser: EKCalendarChooser) {
            done(calendarChooser.selectedCalendars.map(\.calendarIdentifier).sorted())
        }

        func calendarChooserDidCancel(_ calendarChooser: EKCalendarChooser) {
            done(nil)
        }
    }
}
