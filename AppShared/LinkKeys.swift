import Foundation
import UserNotifications

/// Keys shared by the phone and watch ends of WatchConnectivity.
enum LinkKey {
    /// userInfo watch → phone: JSON array of JournalEvent.
    static let events = "events"
    /// applicationContext phone → watch: JSON WatchSnapshot.
    static let snapshot = "snapshot"
    /// file metadata watch → phone: JSON Note.
    static let note = "note"
    /// message watch → phone asking for a fresh snapshot.
    static let request = "request"
}

/// Dictation prompts. The watch registers the same categories so that a phone notification
/// shown on the wrist can open dictation on the watch.
enum Prompt {
    static let workEndCategory = "WORK_END"
    static let noteGapCategory = "NOTE_GAP"
    static let dictateAction = "DICTATE"
    static let laterAction = "LATER"
    static let notTodayAction = "NOT_TODAY"
    static let workEndID = "prompt-work-end"
    static let noteGapID = "prompt-note-gap"

    static func categories() -> Set<UNNotificationCategory> {
        let dictate = UNNotificationAction(identifier: dictateAction, title: String(localized: "Dictate"), options: [.foreground])
        let later = UNNotificationAction(identifier: laterAction, title: String(localized: "Later"), options: [])
        let notToday = UNNotificationAction(identifier: notTodayAction, title: String(localized: "Not today"), options: [])
        return [
            UNNotificationCategory(identifier: workEndCategory, actions: [dictate, later, notToday], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: noteGapCategory, actions: [dictate, later, notToday], intentIdentifiers: [], options: []),
        ]
    }
}
