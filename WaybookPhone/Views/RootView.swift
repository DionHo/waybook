import SwiftUI
import WaybookKit

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab = RootView.initialTab

    /// Screenshots pick a tab with -WaybookTab today|inbox|month|settings, open a day with
    /// -WaybookDay 2026-11-17, or a list with -WaybookScreen timeoff|holidays.
    private static var initialTab: String {
        if demoDay != nil || showPlaces || showHoliday || argument("-WaybookScreen") != nil { return "month" }
        return argument("-WaybookTab") ?? "today"
    }

    private static var demoDay: DayKey? { argument("-WaybookDay").flatMap { DayKey($0) } }

    private static var showPlaces: Bool { ProcessInfo.processInfo.arguments.contains("-WaybookPlaces") }

    /// The demo's Harz weekend (-WaybookHoliday).
    private static var showHoliday: Bool { ProcessInfo.processInfo.arguments.contains("-WaybookHoliday") }

    private static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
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
            NavigationStack {
                if let day = Self.demoDay {
                    DayView(day: day)
                } else if Self.showPlaces {
                    PlacesMapView()
                } else if Self.showHoliday {
                    HolidayView(vacationID: "vdemo-holiday")
                } else if Self.argument("-WaybookScreen") == "timeoff" {
                    TimeOffView()
                } else if Self.argument("-WaybookScreen") == "timeoff-edit" {
                    TimeOffView(openFirst: true)
                } else if Self.argument("-WaybookScreen") == "holidays" {
                    HolidaysView()
                } else {
                    MonthView()
                }
            }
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
