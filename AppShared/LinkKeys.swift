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
    /// userInfo watch → phone: JSON array of TrackPoint (the watch's own track).
    static let track = "track"
    /// userInfo watch → phone: JSON array of Note, dictated with the watch's own text input
    /// (text only, no audio).
    static let notes = "notes"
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

    // Questions answered with background actions (the app doesn't open).
    static let driverCategory = "DRIVER"
    static let droveAction = "I_DROVE"
    static let passengerAction = "PASSENGER"
    static let morningCategory = "HO_MORNING"
    static let startHomeOfficeAction = "START_HO"
    static let notWorkingAction = "NOT_WORKING"
    static let homeOfficeStopCategory = "HO_STOP"
    static let stopAction = "STOP"
    static let keepAction = "KEEP"
    static let morningID = "prompt-ho-morning"
    static let eveningID = "prompt-ho-evening"
    static let leftHomeID = "prompt-ho-left"
    /// Monthly report reminder (opens the app, no actions).
    static let reportCategory = "REPORT"
    static let reportID = "report-monthly"

    static func categories() -> Set<UNNotificationCategory> {
        let dictate = UNNotificationAction(identifier: dictateAction, title: String(localized: "Dictate"), options: [.foreground])
        let later = UNNotificationAction(identifier: laterAction, title: String(localized: "Later"), options: [])
        let notToday = UNNotificationAction(identifier: notTodayAction, title: String(localized: "Not today"), options: [])
        let drove = UNNotificationAction(identifier: droveAction, title: String(localized: "I drove"), options: [])
        let passenger = UNNotificationAction(identifier: passengerAction, title: String(localized: "Passenger"), options: [])
        let startHO = UNNotificationAction(identifier: startHomeOfficeAction, title: String(localized: "Start home office"), options: [])
        let notWorking = UNNotificationAction(identifier: notWorkingAction, title: String(localized: "Not working"), options: [])
        let stop = UNNotificationAction(identifier: stopAction, title: String(localized: "Stop"), options: [])
        let keep = UNNotificationAction(identifier: keepAction, title: String(localized: "Keep running"), options: [])
        return [
            UNNotificationCategory(identifier: workEndCategory, actions: [dictate, later, notToday], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: noteGapCategory, actions: [dictate, later, notToday], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: driverCategory, actions: [drove, passenger], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: morningCategory, actions: [startHO, notWorking], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: homeOfficeStopCategory, actions: [stop, keep], intentIdentifiers: [], options: []),
        ]
    }
}
