import SwiftUI
import WaybookKit

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab = RootView.initialTab

    /// Screenshots pick a tab with -WaybookTab today|inbox|month|settings.
    private static var initialTab: String {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-WaybookTab"), i + 1 < args.count { return args[i + 1] }
        return "today"
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { TodayView() }
                .tabItem { Label("Today", systemImage: "sun.max.fill") }
                .tag("today")
            NavigationStack { InboxView() }
                .tabItem { Label("Inbox", systemImage: "tray.fill") }
                .badge(model.inboxCount)
                .tag("inbox")
            NavigationStack { MonthView() }
                .tabItem { Label("Month", systemImage: "calendar") }
                .tag("month")
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag("settings")
        }
        .sheet(isPresented: $model.showDictation) {
            DictationSheet()
        }
        .alert("Waybook", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}
