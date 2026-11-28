import Foundation
import SwiftUI
import UserNotifications
import WaybookKit
import WidgetKit

@MainActor
final class WatchModel: ObservableObject {
    static let shared = WatchModel()

    let journal = WatchJournal.standard()
    let tracker = WatchTracker()
    @Published private(set) var status: WatchStatus
    @Published var phoneReachable = false
    @Published var showDictation = false
    /// "What did you work on today?" right after stopping on the watch.
    @Published var showStopPrompt = false
    @Published var dictationLanguage: String {
        didSet { SharedContainer.defaults.set(dictationLanguage, forKey: "dictationLanguage") }
    }

    var now: Date { journal.now }
    var calendar: WaybookCalendar { journal.calendar }

    private init() {
        status = journal.status()
        dictationLanguage = SharedContainer.defaults.string(forKey: "dictationLanguage") ?? "de"
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-WaybookScreen"), i + 1 < args.count {
            switch args[i + 1] {
            case "dictate": showDictation = true
            case "prompt": showStopPrompt = true
            default: break
            }
        }
    }

    func refresh() {
        status = journal.status()
        phoneReachable = WatchLink.shared.isReachable
        scheduleGapPromptIfAlone()
        tracker.update(phoneReachable: phoneReachable || journal.isDemo,
                       busy: status.isWorking || status.tripActive || status.isOnVacation)
    }

    var trackWithoutPhone: Bool {
        get { tracker.isEnabled }
        set {
            objectWillChange.send()
            tracker.isEnabled = newValue
            refresh()
        }
    }

    /// Back in front: catch up with the widget's events and the phone.
    func becameActive() {
        refresh()
        WatchLink.shared.sendPending()
        WatchLink.shared.requestSnapshot()
        if SharedContainer.defaults.bool(forKey: WatchJournal.pendingDictationKey) {
            SharedContainer.defaults.set(false, forKey: WatchJournal.pendingDictationKey)
            showDictation = true
        }
    }

    func record(_ kind: EventKind, placeID: String? = nil) {
        let wasWorking = status.isWorking || status.isOnBreak
        do {
            try journal.record(kind, placeID: placeID)
        } catch {
            return
        }
        refresh()
        WatchLink.shared.sendPending()
        WidgetCenter.shared.reloadAllTimelines()
        if wasWorking, status.current == nil, kind == .stop || kind == .endTrip {
            offerDictationAfterStop()
        }
    }

    private func offerDictationAfterStop() {
        let decision = PromptPlanner.workEnd(endedAt: now, lastNoteAt: status.lastNoteAt, settings: PromptSettings(),
                                             calendar: calendar, now: now)
        if decision == .now { presentLater { $0.showStopPrompt = true } }
    }

    /// Opening a sheet while another one is closing gets dropped by SwiftUI; wait for the
    /// dismissal animation first.
    func presentLater(_ change: @escaping (WatchModel) -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            change(self)
        }
    }

    func saveDictation(id: String, startedAt: Date, language: String, duration: TimeInterval, fileName: String) {
        let note = Note(id: id, date: startedAt, language: language, device: .watch, audioFile: fileName,
                        duration: duration, transcriptState: .pending)
        do {
            try journal.store().upsert(note: note)
            try journal.record(.note, noteID: id, at: startedAt)
        } catch {
            return
        }
        refresh()
        WatchLink.shared.sendPending()
    }

    var audioDirectory: URL { journal.directory.appendingPathComponent("audio", isDirectory: true) }

    /// Without the phone, the watch asks after 3 h without a note itself. With the phone
    /// around, the phone's notification (shown on the wrist) does it, so no duplicates.
    private func scheduleGapPromptIfAlone() {
        let center = UNUserNotificationCenter.current()
        let id = "watch-note-gap"
        guard !phoneReachable, !journal.isDemo,
              let date = PromptPlanner.noteGap(current: status.current, lastNoteAt: status.lastNoteAt, lastPromptAt: nil,
                                               settings: PromptSettings(), calendar: calendar, now: now) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "3 h of work without a note")
        content.body = String(localized: "What are you working on?")
        content.categoryIdentifier = Prompt.noteGapCategory
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSince(now)), repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: display helpers

    func title(for seg: Segment) -> String {
        switch seg.kind {
        case .work:
            if seg.isHomeOffice { return String(localized: "Home office") }
            if let place = status.placeName(seg.placeID) { return String(localized: "Work · \(place)") }
            return String(localized: "Work")
        case .travel: return String(localized: "Travel")
        case .break: return String(localized: "Break")
        case .private: return String(localized: "Private")
        }
    }

    var workplaces: [PlaceSummary] { status.places.filter { $0.kind.isWorkplace } }
}
