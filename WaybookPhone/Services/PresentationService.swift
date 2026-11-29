import AVFoundation
import CoreLocation
import Foundation
import MapKit
import Photos
import UIKit
import WaybookKit

/// A photo or video for a holiday: from the Photos library or a folder on the NAS.
struct LibraryMedia: Identifiable {
    enum Source {
        case library(PHAsset)
        case nas(NASFile)
    }

    let item: MediaItem
    let source: Source
    var id: String { item.id }
}

enum PresentationError: LocalizedError {
    case noTemplate
    case media
    case zip

    var errorDescription: String? {
        switch self {
        case .noTemplate: return String(localized: "The presentation template is missing from the app.")
        case .media: return String(localized: "A photo or video could not be read.")
        case .zip: return String(localized: "The zip file could not be created.")
        }
    }
}

/// Builds a holiday's offline presentation (SPEC 9) in Documents/Holidays/<name>/: the
/// template from the bundle, map images rendered with MapKit (that loads the map area, never
/// the track), photos at 2048 px and videos at 1080p (A6) from the library, and data.js.
/// Then a zip of the folder for sharing.
@MainActor
final class PresentationService: ObservableObject {
    @Published private(set) var isBuilding = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var status = ""

    /// Why the NAS photos couldn't be read the last time, if they couldn't.
    @Published private(set) var nasError: String?
    let nas = NASPhotoSource()

    private let photoSide: CGFloat = 2048
    private let mapSize = CGSize(width: 1920, height: 1080)

    var rootDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Holidays", isDirectory: true)
    }

    func folder(for vacation: Vacation, model: AppModel) -> URL {
        rootDirectory.appendingPathComponent(vacation.folderName(calendar: model.calendar), isDirectory: true)
    }

    func zip(for vacation: Vacation, model: AppModel) -> URL {
        rootDirectory.appendingPathComponent(vacation.folderName(calendar: model.calendar) + ".zip")
    }

    func isBuilt(_ vacation: Vacation, model: AppModel) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: vacation, model: model).appendingPathComponent("data.js").path)
    }

    // MARK: - Photos library

    /// true with full or limited access.
    func requestLibraryAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    var hasLibraryAccess: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    /// Photos and videos taken during the holiday; screenshots left out.
    func libraryMedia(for vacation: Vacation, now: Date) -> [LibraryMedia] {
        guard hasLibraryAccess else { return [] }
        let interval = vacation.interval(now: now)
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@",
                                        interval.start as NSDate, interval.end as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        var out: [LibraryMedia] = []
        result.enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image || asset.mediaType == .video, let date = asset.creationDate,
                  !asset.mediaSubtypes.contains(.photoScreenshot) else { return }
            let coordinate = asset.location?.coordinate
            out.append(LibraryMedia(item: MediaItem(id: asset.localIdentifier, date: date, lat: coordinate?.latitude,
                                                    lon: coordinate?.longitude, isVideo: asset.mediaType == .video,
                                                    favorite: asset.isFavorite),
                                    source: .library(asset)))
        }
        return out
    }

    /// Photos and videos of the holiday's time in its NAS folders (SPEC 9.1).
    func nasMedia(for vacation: Vacation, model: AppModel) async -> [LibraryMedia] {
        let folders = vacation.options.nasFolders
        guard !folders.isEmpty, NASPhotoSource.isSetUp(model.settings) else {
            nasError = nil
            return []
        }
        do {
            let files = try await nas.media(in: folders, interval: vacation.interval(now: model.now), settings: model.settings,
                                            timeZone: model.calendar.calendar.timeZone)
            nasError = nil
            return files.map { LibraryMedia(item: $0.item, source: .nas($0)) }
        } catch {
            nasError = String(localized: "Photos on the NAS: \(error.localizedDescription)")
            return []
        }
    }

    func thumbnail(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return try? await image(asset, size: CGSize(width: side, height: side), mode: .aspectFill, options: options)
    }

    // MARK: - Building

    func build(_ vacation: Vacation, model: AppModel) async throws -> URL {
        guard !isBuilding else { throw CancellationError() }
        guard let template = Bundle.main.url(forResource: "Presentation", withExtension: nil) else { throw PresentationError.noTemplate }
        isBuilding = true
        progress = 0
        defer { isBuilding = false }

        let fm = FileManager.default
        let folder = self.folder(for: vacation, model: model)
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder.appendingPathComponent("maps"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.appendingPathComponent("media"), withIntermediateDirectories: true)
        for file in try fm.contentsOfDirectory(at: template, includingPropertiesForKeys: nil) {
            try fm.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
        }

        status = String(localized: "Reading the diary…")
        let diary = model.diary(vacation)
        var found: [LibraryMedia] = []
        if await requestLibraryAccess() { found = libraryMedia(for: vacation, now: model.now) }
        if !vacation.options.nasFolders.isEmpty {
            status = String(localized: "Reading photos on the NAS…")
            found += await nasMedia(for: vacation, model: model)
            found.sort { $0.item.date < $1.item.date }
        }
        let chosen = Set(MediaMatcher.selected(found.map(\.item), options: vacation.options).map(\.id))
        let library = found.filter { chosen.contains($0.id) }
        let steps = Double(diary.count + 1 + library.count)
        var done = 0.0
        func advance() {
            done += 1
            progress = min(1, done / max(1, steps))
        }

        // Maps: one per day with a track or stops, and the whole holiday.
        status = String(localized: "Drawing the maps…")
        var maps: [DayKey: RenderedMap] = [:]
        for day in diary {
            let coordinates = day.route.map { ($0.lat, $0.lon) } + day.stops.map { ($0.lat, $0.lon) }
            if let map = try? await renderMap(coordinates, file: "maps/\(day.day).jpg", in: folder) {
                maps[day.day] = map
            }
            advance()
        }
        let all = diary.flatMap { d in d.route.map { ($0.lat, $0.lon) } + d.stops.map { ($0.lat, $0.lon) } }
        let overviewMap = try? await renderMap(all, file: "maps/overview.jpg", in: folder, minSpan: 5000)
        advance()

        // Media, one after the other: originals may have to come from iCloud first.
        var exported: [PresentationMedia] = []
        var failed = 0
        for (i, m) in library.enumerated() {
            status = String(localized: "Copying photos and videos (\(Int(i + 1)) of \(library.count))…")
            let base = String(format: "media/%04d", i + 1)
            do {
                switch m.source {
                case .library(let asset):
                    if m.item.isVideo {
                        let size = try await exportVideo(asset, to: folder.appendingPathComponent(base + ".mp4"))
                        let poster = try? await exportPhoto(asset, to: folder.appendingPathComponent(base + ".jpg"), side: 1280)
                        exported.append(PresentationMedia(item: m.item, file: base + ".mp4", poster: poster == nil ? nil : base + ".jpg",
                                                          width: size.width, height: size.height, duration: asset.duration))
                    } else {
                        let size = try await exportPhoto(asset, to: folder.appendingPathComponent(base + ".jpg"), side: photoSide)
                        exported.append(PresentationMedia(item: m.item, file: base + ".jpg", width: size.width, height: size.height))
                    }
                case .nas(let file):
                    if m.item.isVideo {
                        let r = try await nas.exportVideo(file, to: folder.appendingPathComponent(base + ".mp4"),
                                                          poster: folder.appendingPathComponent(base + ".jpg"), settings: model.settings)
                        exported.append(PresentationMedia(item: m.item, file: base + ".mp4", poster: r.poster ? base + ".jpg" : nil,
                                                          width: r.width, height: r.height, duration: r.duration))
                    } else {
                        let size = try await nas.exportPhoto(file, to: folder.appendingPathComponent(base + ".jpg"), side: photoSide,
                                                             settings: model.settings)
                        exported.append(PresentationMedia(item: m.item, file: base + ".jpg", width: size.width, height: size.height))
                    }
                }
            } catch {
                failed += 1
            }
            advance()
        }

        status = String(localized: "Writing the presentation…")
        let text = Self.text(calendar: model.calendar)
        var data = PresentationData(title: model.title(of: vacation), subtitle: model.dates(of: vacation),
                                    lang: Self.pageLanguage,
                                    labels: Self.labels,
                                    createdAt: model.now.formatted(date: .abbreviated, time: .omitted))
        data.days = PresentationBuilder.days(diary, media: exported, maps: maps, text: text)
        if let overviewMap { data.overview = PresentationBuilder.overview(diary, rendered: overviewMap) }
        data.stats = Self.stats(days: diary.count, distance: diary.map(\.distance).reduce(0, +),
                                photos: exported.filter { !$0.item.isVideo }.count, videos: exported.filter(\.item.isVideo).count,
                                text: text)
        try data.script().write(to: folder.appendingPathComponent("data.js"), atomically: true, encoding: .utf8)

        status = String(localized: "Packing the zip file…")
        try makeZip(of: folder, to: self.zip(for: vacation, model: model))
        progress = 1
        status = failed == 0 ? "" : String(localized: "\(Int(failed)) photos or videos could not be copied.")
        model.updateVacation(vacation.id) { $0.presentationBuiltAt = model.now }
        return folder
    }

    func makeZip(of folder: URL, to zip: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: zip)
        var coordinationError: NSError?
        var copyError: Error?
        // Reading a folder "for uploading" hands out a zipped copy of it.
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            do {
                try fm.copyItem(at: zipped, to: zip)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if copyError != nil { throw PresentationError.zip }
    }

    /// Removes the folder and the zip (the diary and the photos stay where they are).
    func delete(_ vacation: Vacation, model: AppModel) {
        try? FileManager.default.removeItem(at: folder(for: vacation, model: model))
        try? FileManager.default.removeItem(at: zip(for: vacation, model: model))
        model.updateVacation(vacation.id) { $0.presentationBuiltAt = nil }
    }

    // MARK: - Maps

    nonisolated private static func mercator(_ lat: Double) -> Double { log(tan(.pi / 4 + lat * .pi / 360)) }

    /// A map image of the area around `coordinates`. The projection is read off the snapshot
    /// at two points (MapKit draws Web Mercator), so it holds plain numbers.
    private func renderMap(_ coordinates: [(Double, Double)], file: String, in folder: URL,
                           minSpan: Double = 2000) async throws -> RenderedMap? {
        guard let r = PresentationBuilder.region(coordinates, minSpan: minSpan) else { return nil }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon),
                                            span: MKCoordinateSpan(latitudeDelta: r.latSpan, longitudeDelta: r.lonSpan))
        options.size = mapSize
        options.traitCollection = UITraitCollection { traits in
            traits.displayScale = 1
            traits.userInterfaceStyle = .light
        }
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        let snapshot = try await MKMapSnapshotter(options: options).start()
        let image = snapshot.image
        guard let jpeg = image.jpegData(compressionQuality: 0.8) else { return nil }
        try jpeg.write(to: folder.appendingPathComponent(file))

        let scale = Double(image.scale)
        let latA = r.lat - r.latSpan / 4, latB = r.lat + r.latSpan / 4
        let lonA = r.lon - r.lonSpan / 4, lonB = r.lon + r.lonSpan / 4
        let pa = snapshot.point(for: CLLocationCoordinate2D(latitude: latA, longitude: lonA))
        let pb = snapshot.point(for: CLLocationCoordinate2D(latitude: latB, longitude: lonB))
        let ax = Double(pb.x - pa.x) / (lonB - lonA)
        let bx = Double(pa.x) - ax * lonA
        let ay = Double(pb.y - pa.y) / (Self.mercator(latB) - Self.mercator(latA))
        let by = Double(pa.y) - ay * Self.mercator(latA)
        return RenderedMap(file: file, width: Int(Double(image.size.width) * scale), height: Int(Double(image.size.height) * scale)) { lat, lon in
            ((ax * lon + bx) * scale, (ay * PresentationService.mercator(lat) + by) * scale)
        }
    }

    // MARK: - Media

    private func image(_ asset: PHAsset, size: CGSize, mode: PHImageContentMode, options: PHImageRequestOptions) async throws -> UIImage {
        let once = ResumeOnce()
        return try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: mode, options: options) { image, info in
                // A quick degraded image may come first; wait for the real one.
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                guard once.claim() else { return }
                if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: PresentationError.media)
                }
            }
        }
    }

    /// A JPEG at most `side` pixels on its longer edge; returns its size in pixels.
    private func exportPhoto(_ asset: PHAsset, to url: URL, side: CGFloat) async throws -> (width: Int, height: Int) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        let longer = CGFloat(max(asset.pixelWidth, asset.pixelHeight))
        let scale = longer > 0 ? min(1, side / longer) : 1
        let target = CGSize(width: (CGFloat(asset.pixelWidth) * scale).rounded(), height: (CGFloat(asset.pixelHeight) * scale).rounded())
        let image = try await self.image(asset, size: target, mode: .aspectFit, options: options)
        guard let data = image.jpegData(compressionQuality: 0.82) else { throw PresentationError.media }
        try data.write(to: url)
        return (Int(image.size.width * image.scale), Int(image.size.height * image.scale))
    }

    /// An MP4 of at most 1920×1080 (A6); returns its size in pixels.
    private func exportVideo(_ asset: PHAsset, to url: URL) async throws -> (width: Int, height: Int) {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        let once = ResumeOnce()
        let session: AVAssetExportSession = try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestExportSession(forVideo: asset, options: options,
                                                          exportPreset: AVAssetExportPreset1920x1080) { session, _ in
                guard once.claim() else { return }
                if let session {
                    continuation.resume(returning: session)
                } else {
                    continuation.resume(throwing: PresentationError.media)
                }
            }
        }
        try? FileManager.default.removeItem(at: url)
        try await session.export(to: url, as: .mp4)
        let w = Double(asset.pixelWidth), h = Double(asset.pixelHeight)
        let fit = min(1, 1920 / max(w, h, 1), 1080 / max(min(w, h), 1))
        return (Int((w * fit).rounded()), Int((h * fit).rounded()))
    }

    // MARK: - Words

    /// The page's lang attribute: German or English, like the app's own texts.
    private static var pageLanguage: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return code == "de" ? code : "en"
    }

    private static var labels: [String: String] {
        ["day": String(localized: "Day {n}"),
         "slideshow": String(localized: "Slideshow"),
         "onTheWay": String(localized: "On the way"),
         "stop": String(localized: "Place"),
         "end": String(localized: "The end"),
         "pause": String(localized: "Pause"),
         "play": String(localized: "Play")]
    }

    static func text(calendar: WaybookCalendar) -> PresentationText {
        PresentationText(
            dayTitle: { day in calendar.date(day, hour: 12).formatted(.dateTime.weekday(.wide).day().month(.wide)) },
            time: { $0.formatted(date: .omitted, time: .shortened) },
            distance: { metres in
                let km = metres / 1000
                return km.formatted(.number.precision(.fractionLength(km < 10 ? 1 : 0))) + " km"
            },
            mode: { $0.localizedName })
    }

    private static func stats(days: Int, distance: Double, photos: Int, videos: Int, text: PresentationText) -> [String] {
        var out = [days == 1 ? String(localized: "1 day") : String(localized: "\(Int(days)) days")]
        if distance >= 1000 { out.append(text.distance(distance)) }
        if photos > 0 { out.append(photos == 1 ? String(localized: "1 photo") : String(localized: "\(Int(photos)) photos")) }
        if videos > 0 { out.append(videos == 1 ? String(localized: "1 video") : String(localized: "\(Int(videos)) videos")) }
        return out
    }
}

/// Photos may call a result handler more than once; a continuation must resume exactly once.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
