import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import WaybookKit

/// A photo or video file in a folder on the NAS, with what was read from it.
struct NASFile: Hashable, Sendable {
    /// Relative to the photo address in the settings.
    var path: String
    var item: MediaItem
    /// A small preview in the cache, when the file carried one or Synology made one.
    var thumbnail: URL?
}

/// Photos and videos on the NAS as a presentation source (SPEC 9.1, 4c): plain files read
/// over WebDAV, so neither the Synology Photos app nor its unofficial API is involved. Only
/// the first part of each file is read to learn when (and where) it was taken; the whole file
/// is fetched only when a presentation is built. What was read is cached by path, size and
/// date, so a second look costs one folder listing.
@MainActor
final class NASPhotoSource {
    static let passwordKey = "nas-photos-password"
    /// Enough for the EXIF block of JPEG and most RAW files and the movie header of many videos.
    private static let headerBytes = 256 * 1024
    private static let maxFiles = 3000

    private struct Entry: Codable {
        var size: Int
        var modified: Date?
        var date: Date?
        var lat: Double?
        var lon: Double?
        var isVideo: Bool
        var thumbnail: Bool
    }

    private var index: [String: Entry] = [:]
    private var indexLoaded = false
    /// Folders where Synology's own thumbnails (@eaDir) can't be read over WebDAV.
    private var noSynologyThumbs = Set<String>()

    private var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NASPhotos", isDirectory: true)
    }

    private var indexURL: URL { cacheDirectory.appendingPathComponent("index.json") }

    private func thumbnailURL(_ path: String) -> URL {
        let hash = SHA256.hash(data: Data(path.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(hash + ".jpg")
    }

    /// The photo server: its own login if set, else the backup's.
    static func target(settings: AppSettings) -> WebDAVTarget? {
        guard let base = WebDAVTarget.address(settings.nasPhotosURL) else { return nil }
        let own = !settings.nasPhotosUser.trimmingCharacters(in: .whitespaces).isEmpty
        let user = own ? settings.nasPhotosUser : settings.webdavUser
        guard !user.isEmpty else { return nil }
        let password = Keychain.get(own ? passwordKey : WebDAVTarget.passwordKey) ?? ""
        return WebDAVTarget(base: base, user: user, password: password, pinned: settings.nasPhotosPinned ?? settings.webdavPinned)
    }

    static func isSetUp(_ settings: AppSettings) -> Bool { target(settings: settings) != nil }

    /// Subfolders of `path`, for choosing one.
    func folders(in path: String, settings: AppSettings) async throws -> [String] {
        guard let target = Self.target(settings: settings) else { return [] }
        return try await target.list(path)
            .filter { $0.isDirectory && !NASMedia.isSkippedFolder($0.name) }
            .map(\.name)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The photos and videos in `folders` (and their subfolders) taken within `interval`.
    func media(in folders: [String], interval: DateInterval, settings: AppSettings, timeZone: TimeZone) async throws -> [NASFile] {
        guard !folders.isEmpty, let target = Self.target(settings: settings) else { return [] }
        loadIndex()
        var files: [(path: String, item: RemoteItem)] = []
        for folder in folders {
            try await walk(folder, depth: 0, target: target, into: &files)
        }
        // Read what isn't cached yet, a few at a time.
        let missing = files.filter { f in
            guard let e = index[f.path] else { return true }
            return e.size != f.item.size || e.modified != f.item.modified
        }
        let bytes = Self.headerBytes
        var changed = !missing.isEmpty
        for chunk in stride(from: 0, to: missing.count, by: 4).map({ Array(missing[$0..<min($0 + 4, missing.count)]) }) {
            let jobs = chunk.map { (path: $0.path, item: $0.item, thumbnail: thumbnailURL($0.path)) }
            let read = await withTaskGroup(of: (String, Entry).self) { group in
                for job in jobs {
                    group.addTask {
                        let isVideo = NASMedia.isVideo(job.item.name) ?? false
                        let header = try? await target.read(job.path, bytes: bytes)
                        return (job.path, Self.entry(name: job.item.name, size: job.item.size, modified: job.item.modified,
                                                     isVideo: isVideo, header: header, timeZone: timeZone,
                                                     thumbnail: job.thumbnail))
                    }
                }
                var out: [(String, Entry)] = []
                for await r in group { out.append(r) }
                return out
            }
            for (path, entry) in read { index[path] = entry }
        }
        let matching = files.filter { f in index[f.path]?.date.map { interval.contains($0) } ?? false }
        // Synology's own previews for photos without one inside (HEIC often has it at the end).
        for f in matching where index[f.path]?.thumbnail == false && index[f.path]?.isVideo == false {
            if await fetchSynologyThumbnail(f.path, target: target) { changed = true }
        }
        if changed { saveIndex() }

        return matching.compactMap { f in
            guard let e = index[f.path], let date = e.date else { return nil }
            // A NAS folder is already a choice: its files count as favourites.
            let item = MediaItem(id: "nas:" + f.path, date: date, lat: e.lat, lon: e.lon, isVideo: e.isVideo, favorite: true)
            return NASFile(path: f.path, item: item, thumbnail: e.thumbnail ? thumbnailURL(f.path) : nil)
        }.sorted { $0.item.date < $1.item.date }
    }

    private func walk(_ path: String, depth: Int, target: WebDAVTarget, into files: inout [(path: String, item: RemoteItem)]) async throws {
        guard depth <= 3, files.count < Self.maxFiles else { return }
        for item in try await target.list(path) {
            let child = path.isEmpty ? item.name : path + "/" + item.name
            if item.isDirectory {
                if !NASMedia.isSkippedFolder(item.name) { try await walk(child, depth: depth + 1, target: target, into: &files) }
            } else if NASMedia.isVideo(item.name) != nil {
                files.append((child, item))
            }
        }
    }

    /// When and where from the file's header, its name or, last, the server's file date.
    nonisolated private static func entry(name: String, size: Int, modified: Date?, isVideo: Bool, header: Data?,
                                          timeZone: TimeZone, thumbnail: URL) -> Entry {
        var entry = Entry(size: size, modified: modified, isVideo: isVideo, thumbnail: false)
        if let header {
            if isVideo {
                entry.date = NASMedia.movieDate(in: header)
            } else {
                let source = CGImageSourceCreateIncremental(nil)
                CGImageSourceUpdateData(source, header as CFData, false)
                if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                    let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
                    if let text = exif?[kCGImagePropertyExifDateTimeOriginal] as? String {
                        entry.date = NASMedia.date(exif: text, offset: exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String,
                                                   timeZone: timeZone)
                    }
                    if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
                       let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
                        entry.lat = (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" ? -lat : lat
                        entry.lon = (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" ? -lon : lon
                    }
                }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
                                                kCGImageSourceThumbnailMaxPixelSize: 320,
                                                kCGImageSourceCreateThumbnailWithTransform: true]
                if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                   let data = UIImage(cgImage: thumb).jpegData(compressionQuality: 0.7) {
                    try? FileManager.default.createDirectory(at: thumbnail.deletingLastPathComponent(), withIntermediateDirectories: true)
                    entry.thumbnail = (try? data.write(to: thumbnail)) != nil
                }
            }
        }
        if entry.date == nil { entry.date = NASMedia.date(fromFileName: name, timeZone: timeZone) ?? modified }
        return entry
    }

    /// true when one was saved.
    private func fetchSynologyThumbnail(_ path: String, target: WebDAVTarget) async -> Bool {
        let folder = (path as NSString).deletingLastPathComponent
        guard !noSynologyThumbs.contains(folder) else { return false }
        let name = (path as NSString).lastPathComponent
        let thumb = (folder.isEmpty ? "" : folder + "/") + "@eaDir/\(name)/SYNOPHOTO_THUMB_SM.jpg"
        guard let data = try? await target.read(thumb), UIImage(data: data) != nil else {
            noSynologyThumbs.insert(folder)
            return false
        }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        guard (try? data.write(to: thumbnailURL(path))) != nil else { return false }
        index[path]?.thumbnail = true
        return true
    }

    private func loadIndex() {
        guard !indexLoaded else { return }
        indexLoaded = true
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            index = saved
        }
    }

    private func saveIndex() {
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(index) { try? data.write(to: indexURL, options: .atomic) }
    }

    // MARK: - Export

    /// A JPEG at most `side` pixels on its longer edge, from the downloaded original.
    func exportPhoto(_ file: NASFile, to url: URL, side: CGFloat, settings: AppSettings) async throws -> (width: Int, height: Int) {
        guard let target = Self.target(settings: settings) else { throw PresentationError.media }
        let local = try await target.download(file.path)
        defer { try? FileManager.default.removeItem(at: local) }
        return try await Task.detached(priority: .userInitiated) {
            try Self.writeJPEG(from: local, to: url, side: side)
        }.value
    }

    nonisolated private static func writeJPEG(from source: URL, to url: URL, side: CGFloat) throws -> (width: Int, height: Int) {
        guard let src = CGImageSourceCreateWithURL(source as CFURL, nil) else { throw PresentationError.media }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw PresentationError.media
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw PresentationError.media }
        return (image.width, image.height)
    }

    /// An MP4 of at most 1920×1080 (A6) and a poster frame, from the downloaded original.
    func exportVideo(_ file: NASFile, to url: URL, poster: URL, settings: AppSettings) async throws
        -> (width: Int, height: Int, duration: TimeInterval, poster: Bool) {
        guard let target = Self.target(settings: settings) else { throw PresentationError.media }
        let local = try await target.download(file.path)
        defer { try? FileManager.default.removeItem(at: local) }
        let asset = AVURLAsset(url: local)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else {
            throw PresentationError.media
        }
        try? FileManager.default.removeItem(at: url)
        try await session.export(to: url, as: .mp4)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        var size = CGSize(width: 1920, height: 1080)
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let natural = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) {
            let r = natural.applying(transform)
            size = CGSize(width: abs(r.width), height: abs(r.height))
        }
        let fit = min(1, 1920 / max(size.width, size.height, 1), 1080 / max(min(size.width, size.height), 1))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        var wrotePoster = false
        if let frame = try? await generator.image(at: CMTime(seconds: min(0.5, duration / 2), preferredTimescale: 600)).image,
           let data = UIImage(cgImage: frame).jpegData(compressionQuality: 0.8) {
            wrotePoster = (try? data.write(to: poster)) != nil
        }
        return (Int((size.width * fit).rounded()), Int((size.height * fit).rounded()), duration, wrotePoster)
    }
}
