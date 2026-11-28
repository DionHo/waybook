import AppIntents
import Foundation
import WaybookKit

// Actions for Shortcuts, Siri, the Action button and NFC automations. They run in the app's
// process without opening it. A stop from here may raise the work-end prompt, because the
// app is usually in the background then.

struct ToggleHomeOfficeIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Home Office"
    static var description = IntentDescription("Starts home office, or stops it if it is running. Made for an NFC tag on your desk.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        if let running = model.timeline.running, running.isHomeOffice || (running.kind == .break && running.placeID == Place.homeID) {
            model.record(.stop, promptOnWorkEnd: true)
            let total = Fmt.duration(model.totals(on: model.today).active)
            return .result(dialog: "Home office stopped · \(total) h today")
        }
        model.record(.startHomeOffice)
        return .result(dialog: "Home office started \(Fmt.time(model.now))")
    }
}

struct StartWorkIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Work"
    static var description = IntentDescription("Starts work without a place.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppModel.shared.record(.startWork)
        return .result(dialog: "Work started \(Fmt.time(AppModel.shared.now))")
    }
}

struct StartHomeOfficeIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Home Office"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppModel.shared.record(.startHomeOffice)
        return .result(dialog: "Home office started \(Fmt.time(AppModel.shared.now))")
    }
}

struct StopWorkIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop Work"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        model.record(.stop, promptOnWorkEnd: true)
        return .result(dialog: "Stopped · \(Fmt.duration(model.totals(on: model.today).active)) h today")
    }
}

struct TogglePauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause or Resume"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        if model.timeline.running?.kind == .break {
            model.record(.resume)
            return .result(dialog: "Resumed")
        }
        model.record(.pause)
        return .result(dialog: "Paused")
    }
}

struct StartTripIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Business Trip"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppModel.shared.record(.startTrip)
        return .result(dialog: "Business trip started")
    }
}

struct EndTripIntent: AppIntent {
    static var title: LocalizedStringResource = "End Business Trip"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppModel.shared.record(.endTrip, promptOnWorkEnd: true)
        return .result(dialog: "Business trip ended")
    }
}

struct WaybookShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ToggleHomeOfficeIntent(),
                    phrases: ["Toggle home office in \(.applicationName)"],
                    shortTitle: "Home Office", systemImageName: "house.fill")
        AppShortcut(intent: StopWorkIntent(),
                    phrases: ["Stop work in \(.applicationName)"],
                    shortTitle: "Stop Work", systemImageName: "stop.fill")
        AppShortcut(intent: TogglePauseIntent(),
                    phrases: ["Pause \(.applicationName)"],
                    shortTitle: "Pause", systemImageName: "pause.fill")
        AppShortcut(intent: StartTripIntent(),
                    phrases: ["Start a business trip in \(.applicationName)"],
                    shortTitle: "Business Trip", systemImageName: "car.fill")
    }
}
