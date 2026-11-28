import Foundation
import WaybookKit

/// Copies the data into the folder chosen in the Files app (meant for Synology Drive):
///
///     Waybook/backup/2026-11-28/   events.jsonl, overrides.json, places.json, notes.json, audio/
///     Waybook/logs/2026-11.log     complete work log of the month (not anonymised)
///     Waybook/reports/             monthly reports (PDF, CSV)
///     Waybook/config/policy.yaml   company policy, written on the PC, read here
///
/// Runs when the app is active; File Provider folders often can't be written in the
/// background.
@MainActor
final class BackupService {
    static let keep = 14

    func setFolder(_ url: URL, model: AppModel) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        model.settings.backupBookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        model.settings.backupFolderName = url.lastPathComponent
    }

    /// Backs up once a day when the app comes to the front.
    func backupIfDue(model: AppModel) {
        guard model.settings.backupBookmark != nil, !model.isDemo else { return }
        if let last = model.settings.lastBackup, model.now.timeIntervalSince(last) < 20 * 3600 { return }
        backupNow(model: model)
    }

    func backupNow(model: AppModel) {
        do {
            try run(model: model)
            model.settings.lastBackup = model.now
            model.settings.lastBackupError = nil
        } catch {
            model.settings.lastBackupError = error.localizedDescription
        }
    }

    private func run(model: AppModel) throws {
        guard let bookmark = model.settings.backupBookmark else { throw BackupError.noFolder }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard folder.startAccessingSecurityScopedResource() else { throw BackupError.noAccess }
        defer { folder.stopAccessingSecurityScopedResource() }
        if stale {
            model.settings.backupBookmark = try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }

        let fm = FileManager.default
        let root = folder.appendingPathComponent("Waybook", isDirectory: true)
        let backups = root.appendingPathComponent("backup", isDirectory: true)
        let target = backups.appendingPathComponent(model.calendar.dayKey(model.now).description, isDirectory: true)
        let logs = root.appendingPathComponent("logs", isDirectory: true)

        var coordinationError: NSError?
        var thrown: Error?
        NSFileCoordinator().coordinate(writingItemAt: root, options: [], error: &coordinationError) { rootURL in
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                try fm.createDirectory(at: logs, withIntermediateDirectories: true)
                for file in model.store.dataFiles where fm.fileExists(atPath: file.path) {
                    let dest = target.appendingPathComponent(file.lastPathComponent)
                    try? fm.removeItem(at: dest)
                    try fm.copyItem(at: file, to: dest)
                }
                let audioDest = target.appendingPathComponent("audio", isDirectory: true)
                try fm.createDirectory(at: audioDest, withIntermediateDirectories: true)
                for file in (try? fm.contentsOfDirectory(at: model.store.audioDirectory, includingPropertiesForKeys: nil)) ?? [] {
                    let dest = audioDest.appendingPathComponent(file.lastPathComponent)
                    if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: file, to: dest) }
                }
                // This month's and last month's log, complete.
                let thisMonth = model.calendar.monthInterval(containing: model.now)
                let lastMonth = model.calendar.monthInterval(containing: thisMonth.start.addingTimeInterval(-3600))
                for month in [lastMonth, thisMonth] {
                    let text = WorkLogWriter(calendar: model.calendar, anonymizePrivate: false)
                        .write(timeline: model.timeline, places: model.places, notes: model.notes, range: month,
                               exportedAt: model.now, device: .phone)
                    let key = model.calendar.dayKey(month.start)
                    let name = String(format: "%04d-%02d.log", key.year, key.month)
                    try text.write(to: logs.appendingPathComponent(name), atomically: true, encoding: .utf8)
                }
                // Keep the newest backups only.
                let all = ((try? fm.contentsOfDirectory(atPath: backups.path)) ?? []).filter { DayKey($0) != nil }.sorted()
                for old in all.dropLast(Self.keep) {
                    try? fm.removeItem(at: backups.appendingPathComponent(old))
                }
                _ = rootURL
            } catch {
                thrown = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let thrown { throw thrown }
    }

    // MARK: policy and reports

    /// Waybook/config/policy.yaml; nil when there is none.
    func readPolicy(model: AppModel) throws -> String? {
        try withRoot(model: model) { (root: URL) throws -> String? in
            let url = root.appendingPathComponent("config", isDirectory: true).appendingPathComponent("policy.yaml")
            var text: String?
            var readError: Error?
            var coordinationError: NSError?
            // Coordinated reading makes the file provider download the file first.
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { u in
                guard FileManager.default.fileExists(atPath: u.path) else { return }
                do {
                    text = try String(contentsOf: u, encoding: .utf8)
                } catch {
                    readError = error
                }
            }
            if let coordinationError {
                if coordinationError.domain == NSCocoaErrorDomain && coordinationError.code == NSFileReadNoSuchFileError { return nil }
                throw coordinationError
            }
            if let readError { throw readError }
            return text
        }
    }

    /// Puts the commented defaults into Waybook/config/policy.yaml unless a file is there.
    /// Returns whether it wrote one.
    func writePolicyTemplate(model: AppModel) throws -> Bool {
        try withRoot(model: model) { (root: URL) throws -> Bool in
            let dir = root.appendingPathComponent("config", isDirectory: true)
            let url = dir.appendingPathComponent("policy.yaml")
            var created = false
            var thrown: Error?
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { u in
                do {
                    guard !FileManager.default.fileExists(atPath: u.path) else { return }
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try PolicySet.template.write(to: u, atomically: true, encoding: .utf8)
                    created = true
                } catch {
                    thrown = error
                }
            }
            if let coordinationError { throw coordinationError }
            if let thrown { throw thrown }
            return created
        }
    }

    /// Copies report files into Waybook/reports.
    func saveReports(_ files: [URL], model: AppModel) throws {
        try withRoot(model: model) { (root: URL) throws -> Void in
            let dir = root.appendingPathComponent("reports", isDirectory: true)
            var thrown: Error?
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: dir, options: [], error: &coordinationError) { u in
                do {
                    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
                    for file in files {
                        let dest = u.appendingPathComponent(file.lastPathComponent)
                        try? FileManager.default.removeItem(at: dest)
                        try FileManager.default.copyItem(at: file, to: dest)
                    }
                } catch {
                    thrown = error
                }
            }
            if let coordinationError { throw coordinationError }
            if let thrown { throw thrown }
        }
    }

    /// Runs `body` with the chosen folder's Waybook directory while access is granted.
    private func withRoot<T>(model: AppModel, _ body: (URL) throws -> T) throws -> T {
        guard let bookmark = model.settings.backupBookmark else { throw BackupError.noFolder }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard folder.startAccessingSecurityScopedResource() else { throw BackupError.noAccess }
        defer { folder.stopAccessingSecurityScopedResource() }
        if stale {
            model.settings.backupBookmark = try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        return try body(folder.appendingPathComponent("Waybook", isDirectory: true))
    }

    enum BackupError: LocalizedError {
        case noFolder, noAccess
        var errorDescription: String? {
            switch self {
            case .noFolder: return String(localized: "No backup folder chosen.")
            case .noAccess: return String(localized: "The backup folder can't be opened. Choose it again in Settings.")
            }
        }
    }
}
