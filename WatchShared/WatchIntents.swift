import AppIntents
import Foundation
import WaybookKit
import WidgetKit

// Buttons of the Smart Stack widget. They are compiled into both watch targets; whichever
// process runs them writes to the shared journal, and the app forwards the events to the
// phone the next time it runs.

struct ToggleWorkIntent: AppIntent {
    static var title: LocalizedStringResource = "Start or Stop Work"

    func perform() async throws -> some IntentResult {
        let journal = WatchJournal.standard()
        if journal.status().current != nil {
            try journal.record(.stop)
        } else {
            try journal.record(.startWork)
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct DictateIntent: AppIntent {
    static var title: LocalizedStringResource = "Dictate a Note"
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        // The app looks for this flag when it comes to the front.
        SharedContainer.defaults.set(true, forKey: WatchJournal.pendingDictationKey)
        return .result()
    }
}
