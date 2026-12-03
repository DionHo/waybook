import SwiftUI
import UserNotifications
import WatchConnectivity
import WatchKit
import WaybookKit
import WidgetKit

@main
struct WaybookWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(WatchModel.shared)
                .onOpenURL { url in
                    if url.host == "dictate" { WatchModel.shared.showDictation = true }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { WatchModel.shared.becameActive() }
        }
        // Woken in the background for a phone transfer: stay up until it is delivered, but
        // not beyond the background time watchOS grants, or it ends the app.
        .backgroundTask(.watchConnectivity) {
            let deadline = Date().addingTimeInterval(20)
            while WCSession.default.hasContentPending, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(300))
            }
            await MainActor.run {
                WatchModel.shared.refresh()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Prompt.categories())
        // The demo (simulator screenshots) must not be covered by the permission alert.
        if !WatchJournal.isDemo {
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        MainActor.assumeIsolated {
            WatchLink.shared.model = WatchModel.shared
        }
        WatchLink.shared.activate()
    }

    // Completion-handler forms, called back on the main thread: the async forms call the
    // handler from a background thread, which made the phone app abort on iOS 27.2.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// "Dictate" on a prompt (the watch's own or the phone's shown on the wrist).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let dictate = response.actionIdentifier == Prompt.dictateAction
            || response.actionIdentifier == UNNotificationDefaultActionIdentifier
        DispatchQueue.main.async {
            if dictate {
                MainActor.assumeIsolated { WatchModel.shared.showDictation = true }
            }
            completionHandler()
        }
    }
}
