import SwiftUI
import WaybookKit

@main
struct WaybookWatchApp: App {
    var body: some Scene {
        WindowGroup {
            Text(SharedContainer.isAvailable ? "Waybook" : "Waybook (no App Group)")
        }
    }
}
