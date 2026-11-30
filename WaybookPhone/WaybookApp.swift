import SwiftUI
import WaybookKit

@main
struct WaybookApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(AppModel.shared)
                .environmentObject(AppModel.shared.location)
                .environmentObject(AppModel.shared.presentations)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            let model = AppModel.shared
            model.importMeetings()
            model.rebuild()
            Task {
                await model.reloadPolicyFromFolder()
                model.reports.createMonthlyIfDue(model: model)
                await model.backup.backupIfDue(model: model)
            }
            model.transcriber.processPending()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Runs on every launch, including background relaunches for geofence crossings and
    /// watch transfers, so location monitoring and the watch link must start here.
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated {
            AppModel.shared.start()
        }
        return true
    }
}
