import Foundation

/// The App Group container shared by the watch app and its widgets.
enum SharedContainer {
    /// Read from Info.plist so the identifier lives in one place (project.yml).
    static var groupID: String? {
        Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String
    }

    static var url: URL? {
        guard let groupID else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    /// False when the build lost its App Group entitlement (e.g. a signing problem).
    static var isAvailable: Bool { url != nil }
}
