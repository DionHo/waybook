import Foundation
import NaturalLanguage
import SwiftUI
import UserNotifications
import WatchKit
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
        let decision = PromptPlanner.workEnd(endedAt: now, lastNoteAt: status.lastNoteAt, settings: promptSettings,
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

    /// A note from the watch's own text input (dictation, scribble or keyboard): already text,
    /// and the user saw it before sending, so it needs no transcription or review.
    func saveTextNote(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let id = WaybookID.make()
        let date = now
        let lang = language(of: trimmed)
        dictationLanguage = lang
        let note = Note(id: id, date: date, language: lang, device: .watch, text: trimmed,
                        transcriptState: .done, confirmed: true)
        do {
            try journal.store().upsert(note: note)
            try journal.record(.note, noteID: id, at: date)
        } catch {
            return
        }
        WKInterfaceDevice.current().play(.success)
        refresh()
        WatchLink.shared.sendPending()
    }

    /// Apps can't choose the dictation language (the user picks it in the input screen), so
    /// the note's language is read from the text; the last one used when that's unclear.
    private func language(of text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.german, .english]
        recognizer.processString(text)
        guard let code = recognizer.dominantLanguage?.rawValue else { return dictationLanguage }
        return MeetingNotes.language(code: code)
    }

    /// The phone's choice (off until the phone says otherwise).
    private var promptSettings: PromptSettings { journal.snapshot?.prompts ?? PromptSettings() }

    /// Without the phone, the watch asks after the set time without a note itself. With the phone
    /// around, the phone's notification (shown on the wrist) does it, so no duplicates.
    private func scheduleGapPromptIfAlone() {
        let center = UNUserNotificationCenter.current()
        let id = "watch-note-gap"
        guard !phoneReachable, !journal.isDemo,
              let date = PromptPlanner.noteGap(current: status.current, lastNoteAt: status.lastNoteAt, lastPromptAt: nil,
                                               settings: promptSettings, calendar: calendar, now: now) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(Fmt.interval(promptSettings.noteGap)) of work without a note")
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
