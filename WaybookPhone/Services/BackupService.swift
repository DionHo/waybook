import Foundation
import WaybookKit

/// Backups, logs, reports and policy.yaml, to a folder (Files) and/or a WebDAV server:
///
///     Waybook/backup/2026-11-28/   events.jsonl, overrides.json, places.json, notes.json, …
///     Waybook/audio/ tracks/ motion/   shared by all days; only new or grown files are copied
///     Waybook/logs/2026-11.log     complete work log of the month (not anonymised)
///     Waybook/reports/             monthly reports (PDF, CSV)
///     Waybook/config/policy.yaml   company policy, written on the PC, read here
///     Waybook/holidays/2026-08-norwegen/   holiday presentations (index.html + media), on request
///
/// Runs when the app is active; neither File Provider folders nor a NAS are reliably there
/// in the background.
@MainActor
final class BackupService {
    static let keep = 14

    func setFolder(_ url: URL, model: AppModel) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        model.settings.backupBookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        model.settings.backupFolderName = url.lastPathComponent
    }

    /// The configured places, folder first.
    func targets(model: AppModel) -> [BackupTarget] {
        var list: [BackupTarget] = []
        if let bookmark = model.settings.backupBookmark { list.append(FolderTarget(bookmark: bookmark, model: model)) }
        if let dav = WebDAVTarget(settings: model.settings) { list.append(dav) }
        return list
    }

    /// Backs up once a day when the app comes to the front, to each target that is due.
    func backupIfDue(model: AppModel) async {
        guard !model.isDemo else { return }
        let due = { (last: Date?) in last.map { model.now.timeIntervalSince($0) >= 20 * 3600 } ?? true }
        if model.settings.backupBookmark != nil, due(model.settings.lastBackup) { await backupFolder(model: model) }
        if WebDAVTarget(settings: model.settings) != nil, due(model.settings.lastWebdavBackup) { await backupWebDAV(model: model) }
    }

    func backupFolder(model: AppModel) async {
        guard let bookmark = model.settings.backupBookmark else { return }
        do {
            try await backup(to: FolderTarget(bookmark: bookmark, model: model), model: model)
            model.settings.lastBackup = model.now
            model.settings.lastBackupError = nil
        } catch {
            model.settings.lastBackupError = error.localizedDescription
        }
    }

    func backupWebDAV(model: AppModel) async {
        guard let dav = WebDAVTarget(settings: model.settings) else { return }
        do {
            try await backup(to: dav, model: model)
            model.settings.lastWebdavBackup = model.now
            model.settings.lastWebdavError = nil
        } catch {
            model.settings.lastWebdavError = error.localizedDescription
        }
    }

    private func backup(to target: BackupTarget, model: AppModel) async throws {
        try await target.open()
        defer { target.close() }
        let fm = FileManager.default
        let day = model.calendar.dayKey(model.now).description
        try await target.makeDirectory("Waybook/backup/\(day)")
        for file in model.store.dataFiles where fm.fileExists(atPath: file.path) {
            try await target.write(Data(contentsOf: file), to: "Waybook/backup/\(day)/\(file.lastPathComponent)")
        }
        // Audio, tracks and motion grow by whole files: copy what's new or has grown.
        for dir in [model.store.audioDirectory] + model.store.dataFolders where fm.fileExists(atPath: dir.path) {
            let remoteDir = "Waybook/\(dir.lastPathComponent)"
            try await target.makeDirectory(remoteDir)
            let items = try await target.list(remoteDir)
            let remote = Dictionary(items.map { ($0.name, $0.size) }, uniquingKeysWith: { a, _ in a })
            for file in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? [] {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if remote[file.lastPathComponent] != size {
                    try await target.write(Data(contentsOf: file), to: "\(remoteDir)/\(file.lastPathComponent)")
                }
            }
        }
        // This month's and last month's log, complete.
        try await target.makeDirectory("Waybook/logs")
        let thisMonth = model.calendar.monthInterval(containing: model.now)
        let lastMonth = model.calendar.monthInterval(containing: thisMonth.start.addingTimeInterval(-3600))
        for month in [lastMonth, thisMonth] {
            let text = WorkLogWriter(calendar: model.calendar, anonymizePrivate: false)
                .write(timeline: model.timeline, places: model.places, notes: model.workNotes, range: month,
                       exportedAt: model.now, device: .phone)
            let key = model.calendar.dayKey(month.start)
            try await target.write(Data(text.utf8), to: String(format: "Waybook/logs/%04d-%02d.log", key.year, key.month))
        }
        // Keep the newest backups only.
        let days = try await target.list("Waybook/backup").filter { $0.isDirectory && DayKey($0.name) != nil }.map(\.name).sorted()
        for old in days.dropLast(Self.keep) {
            try await target.delete("Waybook/backup/\(old)")
        }
    }

    // MARK: policy and reports

    /// Waybook/config/policy.yaml from the first target that has one.
    func readPolicy(model: AppModel) async throws -> String? {
        var lastError: Error?
        for target in targets(model: model) {
            do {
                try await target.open()
                defer { target.close() }
                if let data = try await target.read("Waybook/config/policy.yaml") {
                    return String(decoding: data, as: UTF8.self)
                }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return nil
    }

    /// Puts the commented defaults into Waybook/config/policy.yaml wherever there is none.
    /// Returns whether it wrote one.
    func writePolicyTemplate(model: AppModel) async throws -> Bool {
        var created = false
        for target in targets(model: model) {
            try await target.open()
            defer { target.close() }
            if try await target.read("Waybook/config/policy.yaml") == nil {
                try await target.makeDirectory("Waybook/config")
                try await target.write(Data(PolicySet.template.utf8), to: "Waybook/config/policy.yaml")
                created = true
            }
        }
        return created
    }

    /// Writes policy.yaml edited on the iPhone to Waybook/config on every target. Returns
    /// how many took it; throws only when none could be reached.
    func writePolicy(_ text: String, model: AppModel) async throws -> Int {
        var written = 0
        var lastError: Error?
        for target in targets(model: model) {
            do {
                try await target.open()
                defer { target.close() }
                try await target.makeDirectory("Waybook/config")
                try await target.write(Data(text.utf8), to: "Waybook/config/policy.yaml")
                written += 1
            } catch {
                lastError = error
            }
        }
        if written == 0, let lastError { throw lastError }
        return written
    }

    /// Copies report files into Waybook/reports on every target.
    func saveReports(_ files: [URL], model: AppModel) async throws {
        for target in targets(model: model) {
            try await target.open()
            defer { target.close() }
            try await target.makeDirectory("Waybook/reports")
            for file in files {
                try await target.write(Data(contentsOf: file), to: "Waybook/reports/\(file.lastPathComponent)")
            }
        }
    }

    /// Copies a holiday presentation folder to Waybook/holidays/<name>/ on every target;
    /// files already there with the same size are skipped, so a second run only adds what
    /// changed. Returns the number of targets written.
    @discardableResult
    func saveHoliday(_ folder: URL, model: AppModel, progress: (Double) -> Void = { _ in }) async throws -> Int {
        let fm = FileManager.default
        let base = "Waybook/holidays/\(folder.lastPathComponent)"
        var files: [(URL, String)] = []
        if let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
                files.append((url, String(url.path.dropFirst(folder.path.count + 1))))
            }
        }
        let targets = self.targets(model: model)
        var written = 0
        for (t, target) in targets.enumerated() {
            try await target.open()
            defer { target.close() }
            try await target.makeDirectory(base)
            var existing: [String: Int] = [:]
            for dir in ["", "maps", "media"] {
                for item in try await target.list(dir.isEmpty ? base : "\(base)/\(dir)") where !item.isDirectory {
                    existing[dir.isEmpty ? item.name : "\(dir)/\(item.name)"] = item.size
                }
            }
            for (i, (url, relative)) in files.enumerated() {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                // index.html and friends are small and may change with an app update; write them every time.
                if relative.contains("/"), existing[relative] == size { continue }
                let dir = (relative as NSString).deletingLastPathComponent
                if !dir.isEmpty { try await target.makeDirectory("\(base)/\(dir)") }
                try await target.write(Data(contentsOf: url), to: "\(base)/\(relative)")
                progress((Double(t) + Double(i + 1) / Double(max(1, files.count))) / Double(max(1, targets.count)))
            }
            written += 1
        }
        return written
    }

    // MARK: backup as one file

    /// Everything in one zip, for "Save to Files" into any storage app (OneDrive, Synology
    /// Drive …), which iOS allows even where it doesn't allow picking a folder.
    func makeArchive(model: AppModel) throws -> URL {
        let fm = FileManager.default
        let day = model.calendar.dayKey(model.now).description
        let staging = fm.temporaryDirectory.appendingPathComponent("Waybook-\(day)", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        for file in model.store.dataFiles where fm.fileExists(atPath: file.path) {
            try fm.copyItem(at: file, to: staging.appendingPathComponent(file.lastPathComponent))
        }
        for dir in model.store.dataFolders + [model.store.audioDirectory] where fm.fileExists(atPath: dir.path) {
            try fm.copyItem(at: dir, to: staging.appendingPathComponent(dir.lastPathComponent, isDirectory: true))
        }
        let zip = fm.temporaryDirectory.appendingPathComponent("Waybook-Backup-\(day).zip")
        try? fm.removeItem(at: zip)
        var coordinationError: NSError?
        var copyError: Error?
        // Reading a folder "for uploading" hands out a zipped copy of it.
        NSFileCoordinator().coordinate(readingItemAt: staging, options: .forUploading, error: &coordinationError) { zipped in
            do {
                try fm.copyItem(at: zipped, to: zip)
            } catch {
                copyError = error
            }
        }
        try? fm.removeItem(at: staging)
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        return zip
    }

    enum BackupError: LocalizedError {
        case noFolder, noAccess, unreachable
        var errorDescription: String? {
            switch self {
            case .noFolder: return String(localized: "No backup folder chosen.")
            case .noAccess: return String(localized: "The backup folder can't be opened. Choose it again in Settings.")
            case .unreachable: return String(localized: "The backup folder isn't reachable right now (a NAS away from home?). Waybook tries again the next time you open it.")
            }
        }
    }
}

struct RemoteItem {
    var name: String
    var size: Int
    var isDirectory: Bool
    var modified: Date? = nil
}

/// A place for backups. Paths are relative to its root and use "/".
@MainActor
protocol BackupTarget {
    /// Before a batch of operations; throws when the target can't be reached.
    func open() async throws
    func close()
    /// Creates the folder and the ones above it; existing ones are fine.
    func makeDirectory(_ path: String) async throws
    func write(_ data: Data, to path: String) async throws
    /// nil when the file isn't there.
    func read(_ path: String) async throws -> Data?
    /// Empty when the folder isn't there.
    func list(_ path: String) async throws -> [RemoteItem]
    func delete(_ path: String) async throws
}

/// A folder chosen in the Files app (On My iPhone, iCloud Drive, a server connected over SMB).
@MainActor
final class FolderTarget: BackupTarget {
    private let bookmark: Data
    private weak var model: AppModel?
    private var folder: URL?

    init(bookmark: Data, model: AppModel) {
        self.bookmark = bookmark
        self.model = model
    }

    /// A folder on a NAS is only there on the home network: that's "not reachable", tried
    /// again next time, not a broken choice.
    func open() async throws {
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            throw BackupService.BackupError.unreachable
        }
        guard url.startAccessingSecurityScopedResource() else { throw BackupService.BackupError.noAccess }
        guard FileManager.default.fileExists(atPath: url.path) else {
            url.stopAccessingSecurityScopedResource()
            throw BackupService.BackupError.unreachable
        }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            model?.settings.backupBookmark = fresh
        }
        folder = url
    }

    func close() {
        folder?.stopAccessingSecurityScopedResource()
        folder = nil
    }

    private func url(_ path: String) throws -> URL {
        guard let folder else { throw BackupService.BackupError.noAccess }
        return path.split(separator: "/").reduce(folder) { $0.appendingPathComponent(String($1)) }
    }

    /// Coordinated, so a file provider fetches or uploads around our access.
    private func coordinated<T>(_ url: URL, writing: Bool, _ body: (URL) throws -> T) throws -> T {
        var result: Result<T, Error>?
        var coordinationError: NSError?
        let c = NSFileCoordinator()
        if writing {
            c.coordinate(writingItemAt: url, options: [], error: &coordinationError) { u in result = Result { try body(u) } }
        } else {
            c.coordinate(readingItemAt: url, options: [], error: &coordinationError) { u in result = Result { try body(u) } }
        }
        if let coordinationError { throw coordinationError }
        return try result!.get()
    }

    func makeDirectory(_ path: String) async throws {
        let u = try url(path)
        try coordinated(u, writing: true) { try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
    }

    func write(_ data: Data, to path: String) async throws {
        let u = try url(path)
        try coordinated(u, writing: true) { try data.write(to: $0, options: .atomic) }
    }

    func read(_ path: String) async throws -> Data? {
        let u = try url(path)
        return try coordinated(u, writing: false) { FileManager.default.fileExists(atPath: $0.path) ? try Data(contentsOf: $0) : nil }
    }

    func list(_ path: String) async throws -> [RemoteItem] {
        let u = try url(path)
        let items = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey])) ?? []
        return items.map { item in
            let values = try? item.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            return RemoteItem(name: item.lastPathComponent, size: values?.fileSize ?? 0, isDirectory: values?.isDirectory ?? false)
        }
    }

    func delete(_ path: String) async throws {
        let u = try url(path)
        try coordinated(u, writing: true) { try? FileManager.default.removeItem(at: $0) }
    }
}
