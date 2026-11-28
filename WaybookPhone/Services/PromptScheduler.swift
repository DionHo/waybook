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
                content.title = String(localized: "3 h of work without a note")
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

    func muteForToday() {
        guard let model else { return }
        model.settings.prompts.mutedUntil = PromptPlanner.muteUntil(after: model.now, settings: model.settings.prompts,
                                                                     calendar: model.calendar)
        center.removePendingNotificationRequests(withIdentifiers: [Prompt.workEndID, Prompt.noteGapID])
        model.settings.scheduledGapPromptAt = nil
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        await MainActor.run {
            switch action {
            case Prompt.dictateAction, UNNotificationDefaultActionIdentifier:
                self.model?.showDictation = true
            case Prompt.notTodayAction:
                self.muteForToday()
            default:
                break
            }
        }
    }
}
