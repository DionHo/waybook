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
    /// Calendars just picked that Waybook's own access doesn't see (names from the picker).
    @State private var unreadable: [String] = []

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
                Text("Meetings of the chosen calendars become descriptions of your work time once they are over, as from the PC's calendar, and policy breaks are placed around them. Choose only work calendars: every meeting in them counts as work. Waybook only reads the calendar; the meetings go only into your own backups and work log.")
            }
            let hidden = model.settings.calendarIDs.count - model.calendars.calendars(model.settings.calendarIDs).count
            if status == .fullAccess && hidden > 0 {
                Section {
                    if unreadable.isEmpty {
                        Text("Chosen calendars Waybook can't read: \(Int(hidden))")
                    }
                    ForEach(unreadable, id: \.self) { name in
                        Label {
                            Text(verbatim: name)
                        } icon: {
                            Image(systemName: "lock.fill")
                        }
                    }
                } header: {
                    Text("Not readable")
                } footer: {
                    Text("Your company's device management keeps these calendars from apps it didn't install. Apple's picker still lists them, but Waybook gets no meetings from them. The PC companion can read the work calendar from Outlook instead.")
                }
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
            CalendarChooser(store: model.calendars.store, selected: model.settings.calendarIDs) { chosen in
                if let chosen {
                    model.setCalendars(chosen.map(\.calendarIdentifier).sorted())
                    // A managed (company) account's calendars show up in the system picker
                    // but are filtered out of the app's own EventKit access.
                    unreadable = chosen.filter { model.calendars.store.calendar(withIdentifier: $0.calendarIdentifier) == nil }
                        .map { cal in [cal.title, cal.source?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") }
                }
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

/// EventKit's own calendar picker; reports the chosen calendars, or nil when cancelled.
struct CalendarChooser: UIViewControllerRepresentable {
    let store: EKEventStore
    let selected: [String]
    let done: ([EKCalendar]?) -> Void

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
        var done: ([EKCalendar]?) -> Void

        init(done: @escaping ([EKCalendar]?) -> Void) {
            self.done = done
        }

        func calendarChooserDidFinish(_ calendarChooser: EKCalendarChooser) {
            done(Array(calendarChooser.selectedCalendars))
        }

        func calendarChooserDidCancel(_ calendarChooser: EKCalendarChooser) {
            done(nil)
        }
    }
}
