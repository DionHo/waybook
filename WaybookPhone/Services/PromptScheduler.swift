import Foundation
import UserNotifications
import WaybookKit

/// Local notifications asking for a dictation (SPEC 5.4). They are scheduled on the phone;
/// iOS shows them on the watch when the phone is locked, and the watch app handles the
/// "Dictate" action there.
@MainActor
final class PromptScheduler: NSObject, UNUserNotificationCenterDelegate {
    weak var model: AppModel?
    private let center = UNUserNotificationCenter.current()

    func register() {
        center.delegate = self
        center.setNotificationCategories(Prompt.categories())
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Work stopped by a geofence or a Shortcut while the app was in the background.
    func workEnded(at end: Date, placeName: String?) {
        guard let model else { return }
        let lastNote = model.notes.map(\.date).max()
        let decision = PromptPlanner.workEnd(endedAt: end, lastNoteAt: lastNote, settings: model.settings.prompts,
                                             calendar: model.calendar, now: model.now)
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = Prompt.workEndCategory
        content.sound = .default
        let trigger: UNNotificationTrigger
        switch decision {
        case .skip:
            return
        case .now:
            content.title = String(localized: "What did you work on today?")
            if let placeName {
                content.body = String(localized: "You left \(placeName) at \(Fmt.time(end)).")
            } else {
                content.body = String(localized: "Work stopped at \(Fmt.time(end)).")
            }
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        case .at(let date):
            content.title = String(localized: "Yesterday: anything to add?")
            content.body = String(localized: "Your work day ended at \(Fmt.time(end)).")
            let comps = model.calendar.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        }
        center.add(UNNotificationRequest(identifier: Prompt.workEndID, content: content, trigger: trigger))
    }

    /// Recomputes the "3 h without a note" prompt after every change.
    func rescheduleNoteGap() {
        guard let model else { return }
        var settings = model.settings
        if let scheduled = settings.scheduledGapPromptAt, scheduled <= model.now {
            // It has fired; count from there so it doesn't come straight back.
            settings.lastGapPromptAt = scheduled
            settings.scheduledGapPromptAt = nil
        }
        let date = PromptPlanner.noteGap(current: model.timeline.running, lastNoteAt: model.notes.map(\.date).max(),
                                         lastPromptAt: settings.lastGapPromptAt, settings: settings.prompts,
                                         calendar: model.calendar, now: model.now)
        if date != settings.scheduledGapPromptAt {
            center.removePendingNotificationRequests(withIdentifiers: [Prompt.noteGapID])
            if let date {
                let content = UNMutableNotificationContent()
                content.title = String(localized: "\(Fmt.interval(settings.prompts.noteGap)) of work without a note")
                content.body = String(localized: "What are you working on?")
                content.categoryIdentifier = Prompt.noteGapCategory
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSince(model.now)), repeats: false)
                center.add(UNNotificationRequest(identifier: Prompt.noteGapID, content: content, trigger: trigger))
            }
            settings.scheduledGapPromptAt = date
        }
        if settings != model.settings { model.settings = settings }
    }

    // MARK: driver question

    /// One notification per finished car leg that nobody answered and that wasn't asked yet.
    func askDriverQuestions() {
        guard let model, !model.isDemo else { return }
        var asked = model.settings.askedDriverLegs.filter { model.now.timeIntervalSince($0.value) < 60 * 24 * 3600 }
        for leg in model.carLegsToAnswer where asked[leg.id] == nil && leg.end(or: model.now) > model.now.addingTimeInterval(-12 * 3600) {
            let content = UNMutableNotificationContent()
            let km = (model.distance(of: leg) / 1000).rounded()
            content.title = String(localized: "Car trip \(Fmt.time(leg.start))–\(Fmt.time(leg.end(or: model.now)))")
            content.body = km > 0
                ? String(localized: "\(Int(km)) km. Did you drive yourself?")
                : String(localized: "Did you drive yourself?")
            content.categoryIdentifier = Prompt.driverCategory
            content.userInfo = ["refDate": leg.start.addingTimeInterval(leg.duration(now: model.now) / 2).timeIntervalSince1970]
            content.sound = .default
            center.add(UNNotificationRequest(identifier: "driver-" + leg.id, content: content,
                                             trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)))
            asked[leg.id] = model.now
        }
        if asked != model.settings.askedDriverLegs { model.settings.askedDriverLegs = asked }
    }

    // MARK: home office

    /// The morning question and the 20:00 reminder, recomputed after every change.
    func rescheduleHomeOffice() {
        guard let model else { return }
        center.removePendingNotificationRequests(withIdentifiers: [Prompt.morningID, Prompt.eveningID])
        let cal = model.calendar
        if model.settings.morningQuestion,
           let date = HomeOfficePlanner.morningQuestion(now: model.now, atHome: HomeOfficePlanner.isAtHome(events: model.store.events),
                                                        timeline: model.timeline, calendar: cal,
                                                        hour: model.settings.morningMinute / 60, minute: model.settings.morningMinute % 60,
                                                        isWorkday: { day in !model.isDayOff(day) }) {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Working from home today?")
            content.body = String(localized: "You're still at home on a workday.")
            content.categoryIdentifier = Prompt.morningCategory
            content.sound = .default
            let comps = cal.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            center.add(UNNotificationRequest(identifier: Prompt.morningID, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
        if let running = model.timeline.running,
           let date = HomeOfficePlanner.eveningReminder(running: running, now: model.now, calendar: cal) {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Home office still running")
            content.body = String(localized: "Since \(Fmt.time(running.start)). Stop it now?")
            content.categoryIdentifier = Prompt.homeOfficeStopCategory
            content.sound = .default
            let comps = cal.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            center.add(UNNotificationRequest(identifier: Prompt.eveningID, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
    }

    /// Left home while home office runs: offer to stop it at the time of leaving.
    func homeOfficeLeft(at date: Date, since start: Date) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Home office still running since \(Fmt.time(start))")
        content.body = String(localized: "You left home at \(Fmt.time(date)). Stop it then?")
        content.categoryIdentifier = Prompt.homeOfficeStopCategory
        content.userInfo = ["stopAt": date.timeIntervalSince1970]
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Prompt.leftHomeID, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)))
    }

    // MARK: monthly report

    /// On the 1st at 08:20, a reminder to open the app; opening it creates last month's
    /// reports (or the Inbox asks when items are open).
    func scheduleMonthlyReport() {
        guard let model, !model.isDemo else { return }
        center.removePendingNotificationRequests(withIdentifiers: [Prompt.reportID])
        guard model.settings.monthlyReports else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Monthly report")
        content.body = String(localized: "Last month is over. Open Waybook to create its reports.")
        content.categoryIdentifier = Prompt.reportCategory
        content.sound = .default
        var comps = DateComponents()
        comps.day = 1
        comps.hour = 8
        comps.minute = 20
        center.add(UNNotificationRequest(identifier: Prompt.reportID, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)))
    }

    func muteForToday() {
        guard let model else { return }
        model.settings.prompts.mutedUntil = PromptPlanner.muteUntil(after: model.now, settings: model.settings.prompts,
                                                                     calendar: model.calendar)
        center.removePendingNotificationRequests(withIdentifiers: [Prompt.workEndID, Prompt.noteGapID])
        model.settings.scheduledGapPromptAt = nil
    }

    // MARK: UNUserNotificationCenterDelegate

    // The completion-handler forms on purpose: for the async ones Swift calls the hidden
    // completion handler from a background thread, and since iOS 27.2 UIKit aborts the app
    // when the tap's handler isn't called on the main thread (crash on every tap, 0.6.0).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        let info = response.notification.request.content.userInfo
        let refDate = (info["refDate"] as? Double).map { Date(timeIntervalSince1970: $0) }
        let stopAt = (info["stopAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.handle(action: action, category: category, refDate: refDate, stopAt: stopAt)
            }
            completionHandler()
        }
    }

    private func handle(action: String, category: String, refDate: Date?, stopAt: Date?) {
        guard let model else { return }
        switch action {
        case Prompt.dictateAction:
            model.showDictation = true
        case UNNotificationDefaultActionIdentifier:
            // Tapping the notification itself: dictation prompts open dictation, the
            // others open the app (the Inbox has the same questions).
            if category == Prompt.workEndCategory || category == Prompt.noteGapCategory { model.showDictation = true }
        case Prompt.notTodayAction:
            self.muteForToday()
        case Prompt.droveAction, Prompt.passengerAction:
            if let refDate {
                model.record(.driverAnswer, refDate: refDate, value: action == Prompt.droveAction ? "driver" : "passenger")
            }
        case Prompt.startHomeOfficeAction:
            model.record(.startHomeOffice)
        case Prompt.stopAction:
            model.record(.stop, at: stopAt.map { max($0, model.timeline.running?.start ?? $0) })
        default:
            break
        }
    }
}
