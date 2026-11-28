import Foundation

/// The App Group container shared by the watch app and its widgets.
enum SharedContainer {
    /// Read from Info.plist so the identifier lives in one place (project.yml).
    static var groupID: String? {
        Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String
    }

    static var groupURL: URL? {
        guard let groupID else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    /// False when the build lost its App Group entitlement (e.g. a signing problem); the
    /// widgets then can't see the app's data.
    static var isAvailable: Bool { groupURL != nil }

    /// The group container, or the app's own folder when there is no App Group (unsigned
    /// simulator builds), so the app still works.
    static var directory: URL {
        groupURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var defaults: UserDefaults {
        groupID.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }
}
