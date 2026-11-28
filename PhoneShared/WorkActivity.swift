import ActivityKit
import Foundation

/// The Live Activity while working: shared by the app (starts and updates it) and the
/// widget extension (draws it). Timers tick by themselves, so updates are only needed when
/// what is running changes.
struct WorkActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "Work · Office", "Home office", "Break", "Travel · Car".
        var title: String
        var symbol: String
        /// Start of the running entry.
        var since: Date
        /// A counting-up timer started here shows today's working time; nil on a break.
        var todayReference: Date?
        var isBreak: Bool
    }
}
