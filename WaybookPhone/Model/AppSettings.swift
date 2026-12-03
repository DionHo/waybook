import Foundation
import WaybookKit

/// Small per-device settings, kept in UserDefaults as one JSON blob.
struct AppSettings: Codable, Equatable {
    var prompts = PromptSettings()
    /// "de" or "en": the default for new dictations.
    var dictationLanguage = "de"
    /// Business trips are detected beyond this distance from home and every work site.
    var tripDetection = true
    var tripMinDistanceKm: Double = 20
    /// "Working from home today?" on workdays at this time (minutes after midnight).
    var morningQuestion = true
    var morningMinute = 8 * 60 + 30
    /// Car legs already asked about (segment id → when), so each is asked once.
    var askedDriverLegs: [String: Date] = [:]
    /// The 3 h prompt that is currently scheduled, and the last one that fired; together they
    /// keep the prompt from re-firing right after it was shown.
    var scheduledGapPromptAt: Date?
    var lastGapPromptAt: Date?
    /// Security-scoped bookmark of the Synology Drive folder.
    var backupBookmark: Data?
    var backupFolderName: String?
    var lastBackup: Date?
    var lastBackupError: String?
    /// Backups to a WebDAV server (the NAS). The password is in the keychain.
    var webdavURL = ""
    var webdavUser = ""
    /// SHA-256 of the NAS's own certificate, trusted by the user.
    var webdavPinned: String?
    var lastWebdavBackup: Date?
    var lastWebdavError: String?
    /// The last exchange with the PC companion (Wi-Fi or QR codes).
    var lastPCExchange: Date?
    /// When policy.yaml was last taken over from the folder, and why reading it failed.
    var policyLoadedAt: Date?
    var policyError: String?
    /// Both reports of last month, created when the app is opened on the 1st or later.
    var monthlyReports = true
    /// "2026-11": the month whose reports were created, and the one the user dealt with.
    var lastReportMonth: String?
    var reportSharedMonth: String?
    /// Holiday track: GPS to about 10 m (true) or about 100 m, which lasts longer on battery.
    var vacationPreciseTrack = true
    /// Farther from home than this on a day off or during a holiday, the route is recorded.
    var awayRadiusKm: Double = 30
    /// Photos on the NAS as a source for holiday presentations (SPEC 9.1), read over WebDAV.
    /// An empty user means the backup's login; a separate password is in the keychain.
    var nasPhotosURL = ""
    var nasPhotosUser = ""
    var nasPhotosPinned: String?
    /// policy.yaml was edited in the app and the backup folder doesn't have it yet; until it
    /// does, the folder's older copy must not replace it.
    var policyUploadPending = false
    /// The Live Activity while working; iOS also shows it in the watch's Smart Stack.
    var liveActivity = false
    /// A lunch break is assumed on work days without one (SPEC 6.2), to confirm or change.
    var presumeLunch = true
    /// Minutes after midnight.
    var lunchStart = 12 * 60
    /// Overrides policy.yaml's minimum break (the first rule, usually after 6 h); nil keeps it.
    var minBreakMinutes: Int?
    /// iPhone calendars whose meetings become descriptions (SPEC 7.2), by EventKit identifier.
    var calendarIDs: [String] = []
    /// Meeting notes made so far (note id → meeting end), so a deleted one doesn't come back.
    var calendarHandled: [String: Date] = [:]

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

/// Tolerant decoding: settings saved by an older version lack the newer keys; those get
/// their defaults instead of failing the whole decode (which would reset everything).
extension AppSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        prompts = (try? c.decodeIfPresent(PromptSettings.self, forKey: .prompts)) ?? d.prompts
        dictationLanguage = (try? c.decodeIfPresent(String.self, forKey: .dictationLanguage)) ?? d.dictationLanguage
        tripDetection = (try? c.decodeIfPresent(Bool.self, forKey: .tripDetection)) ?? d.tripDetection
        tripMinDistanceKm = (try? c.decodeIfPresent(Double.self, forKey: .tripMinDistanceKm)) ?? d.tripMinDistanceKm
        morningQuestion = (try? c.decodeIfPresent(Bool.self, forKey: .morningQuestion)) ?? d.morningQuestion
        morningMinute = (try? c.decodeIfPresent(Int.self, forKey: .morningMinute)) ?? d.morningMinute
        askedDriverLegs = (try? c.decodeIfPresent([String: Date].self, forKey: .askedDriverLegs)) ?? d.askedDriverLegs
        scheduledGapPromptAt = try? c.decodeIfPresent(Date.self, forKey: .scheduledGapPromptAt)
        lastGapPromptAt = try? c.decodeIfPresent(Date.self, forKey: .lastGapPromptAt)
        backupBookmark = try? c.decodeIfPresent(Data.self, forKey: .backupBookmark)
        backupFolderName = try? c.decodeIfPresent(String.self, forKey: .backupFolderName)
        lastBackup = try? c.decodeIfPresent(Date.self, forKey: .lastBackup)
        lastBackupError = try? c.decodeIfPresent(String.self, forKey: .lastBackupError)
        webdavURL = (try? c.decodeIfPresent(String.self, forKey: .webdavURL)) ?? d.webdavURL
        webdavUser = (try? c.decodeIfPresent(String.self, forKey: .webdavUser)) ?? d.webdavUser
        webdavPinned = try? c.decodeIfPresent(String.self, forKey: .webdavPinned)
        lastWebdavBackup = try? c.decodeIfPresent(Date.self, forKey: .lastWebdavBackup)
        lastWebdavError = try? c.decodeIfPresent(String.self, forKey: .lastWebdavError)
        lastPCExchange = try? c.decodeIfPresent(Date.self, forKey: .lastPCExchange)
        policyLoadedAt = try? c.decodeIfPresent(Date.self, forKey: .policyLoadedAt)
        policyError = try? c.decodeIfPresent(String.self, forKey: .policyError)
        monthlyReports = (try? c.decodeIfPresent(Bool.self, forKey: .monthlyReports)) ?? d.monthlyReports
        lastReportMonth = try? c.decodeIfPresent(String.self, forKey: .lastReportMonth)
        reportSharedMonth = try? c.decodeIfPresent(String.self, forKey: .reportSharedMonth)
        vacationPreciseTrack = (try? c.decodeIfPresent(Bool.self, forKey: .vacationPreciseTrack)) ?? d.vacationPreciseTrack
        awayRadiusKm = (try? c.decodeIfPresent(Double.self, forKey: .awayRadiusKm)) ?? d.awayRadiusKm
        nasPhotosURL = (try? c.decodeIfPresent(String.self, forKey: .nasPhotosURL)) ?? d.nasPhotosURL
        nasPhotosUser = (try? c.decodeIfPresent(String.self, forKey: .nasPhotosUser)) ?? d.nasPhotosUser
        nasPhotosPinned = try? c.decodeIfPresent(String.self, forKey: .nasPhotosPinned)
        policyUploadPending = (try? c.decodeIfPresent(Bool.self, forKey: .policyUploadPending)) ?? d.policyUploadPending
        liveActivity = (try? c.decodeIfPresent(Bool.self, forKey: .liveActivity)) ?? d.liveActivity
        presumeLunch = (try? c.decodeIfPresent(Bool.self, forKey: .presumeLunch)) ?? d.presumeLunch
        lunchStart = (try? c.decodeIfPresent(Int.self, forKey: .lunchStart)) ?? d.lunchStart
        minBreakMinutes = try? c.decodeIfPresent(Int.self, forKey: .minBreakMinutes)
        calendarIDs = (try? c.decodeIfPresent([String].self, forKey: .calendarIDs)) ?? d.calendarIDs
        calendarHandled = (try? c.decodeIfPresent([String: Date].self, forKey: .calendarHandled)) ?? d.calendarHandled
    }
}
