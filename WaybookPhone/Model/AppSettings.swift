import Foundation
import WaybookKit

/// Small per-device settings, kept in UserDefaults as one JSON blob.
struct AppSettings: Codable, Equatable {
    var prompts = PromptSettings()
    /// "de" or "en": the default for new dictations.
    var dictationLanguage = "de"
    var weeklyTarget: TimeInterval = 35 * 3600
    /// The 3 h prompt that is currently scheduled, and the last one that fired; together they
    /// keep the prompt from re-firing right after it was shown.
    var scheduledGapPromptAt: Date?
    var lastGapPromptAt: Date?
    /// Security-scoped bookmark of the Synology Drive folder.
    var backupBookmark: Data?
    var backupFolderName: String?
    var lastBackup: Date?
    var lastBackupError: String?

    private static let key = "settings"

    static func load(from defaults: UserDefaults) -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: AppSettings.key)
        }
    }
}
