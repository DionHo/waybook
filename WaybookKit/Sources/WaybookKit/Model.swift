import Foundation

// MARK: - Places

public enum PlaceKind: String, Codable, CaseIterable, Sendable {
    case home
    case workSite = "work-site"
    case customer
    case `private`

    /// Being here during the day counts as being at work.
    public var isWorkplace: Bool { self == .workSite || self == .customer }
}

public struct Place: Codable, Identifiable, Hashable, Sendable {
    /// Fixed ids for the two places every setup has; others get generated ids.
    public static let homeID = "home"
    public static let officeID = "office"

    public var id: String
    public var name: String
    public var kind: PlaceKind
    public var latitude: Double
    public var longitude: Double
    /// Metres. Geofences below ~100 m are unreliable on iOS.
    public var radius: Double
    /// Further circles of the same place, each with its own radius: a large site is better
    /// covered by several circles than by one huge one. Inside any of them counts as there.
    public var areas: [PlaceArea]

    public init(id: String, name: String, kind: PlaceKind, latitude: Double, longitude: Double, radius: Double = 150,
                areas: [PlaceArea] = []) {
        self.id = id
        self.name = name
        self.kind = kind
        self.latitude = latitude
        self.longitude = longitude
        self.radius = radius
        self.areas = areas
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(PlaceKind.self, forKey: .kind)
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        radius = (try? c.decodeIfPresent(Double.self, forKey: .radius)) ?? 150
        areas = (try? c.decodeIfPresent([PlaceArea].self, forKey: .areas)) ?? []
    }

    /// The main circle first, then the further ones.
    public var circles: [PlaceArea] {
        [PlaceArea(latitude: latitude, longitude: longitude, radius: radius)] + areas
    }

    /// Replaces circle `index` of `circles`.
    public mutating func setCircle(_ index: Int, to circle: PlaceArea) {
        if index == 0 {
            latitude = circle.latitude
            longitude = circle.longitude
            radius = circle.radius
        } else if areas.indices.contains(index - 1) {
            areas[index - 1] = circle
        }
    }
}

/// One circle of a place.
public struct PlaceArea: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var radius: Double

    public init(latitude: Double, longitude: Double, radius: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.radius = radius
    }
}

// MARK: - Segments

public enum SegmentKind: String, Codable, CaseIterable, Sendable {
    case work
    case travel
    case `break`
    case `private`

    /// Work and travel both count as working time (travel counts fully, SPEC 6.1).
    public var isActive: Bool { self == .work || self == .travel }
}

public enum EntryState: String, Codable, CaseIterable, Sendable {
    /// Produced by rules from raw observations; may still change.
    case detected
    /// Accepted by the user; frozen.
    case confirmed
    /// Changed by the user; detection no longer touches it.
    case edited
}

public enum TransportMode: String, Codable, CaseIterable, Sendable {
    case car, train, plane, bus, bike, walk, other

    /// Only car legs raise the "did you drive?" question; everything else is passenger.
    public var canDriveYourself: Bool { self == .car }
}

public enum EntrySource: String, Codable, CaseIterable, Sendable {
    /// `track`: derived from the GPS track of a trip.
    case phone, watch, geofence, pc, `import`, track

    /// Entered by a person on one of the devices (not detected or imported).
    public var isManual: Bool { self == .phone || self == .watch || self == .pc }
}

public enum DeviceKind: String, Codable, CaseIterable, Sendable {
    case phone, watch, pc

    var entrySource: EntrySource {
        switch self {
        case .phone: return .phone
        case .watch: return .watch
        case .pc: return .pc
        }
    }
}

/// One interval of the day. `end == nil` means it is still running.
public struct Segment: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var start: Date
    public var end: Date?
    public var kind: SegmentKind
    public var placeID: String?
    public var transport: TransportMode?
    /// Car legs only: true = you drove, false = passenger, nil = not answered yet.
    public var drove: Bool?
    public var label: String?
    public var state: EntryState
    public var source: EntrySource
    /// When the user last changed it; used to spot conflicts on log import.
    public var updatedAt: Date?

    public init(id: String, start: Date, end: Date?, kind: SegmentKind, placeID: String? = nil,
                transport: TransportMode? = nil, drove: Bool? = nil, label: String? = nil,
                state: EntryState, source: EntrySource, updatedAt: Date? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.kind = kind
        self.placeID = placeID
        self.transport = transport
        self.drove = drove
        self.label = label
        self.state = state
        self.source = source
        self.updatedAt = updatedAt
    }

    public var isRunning: Bool { end == nil }

    public func end(or now: Date) -> Date { end ?? max(now, start) }

    public func duration(now: Date) -> TimeInterval { end(or: now).timeIntervalSince(start) }

    /// Seconds of this segment inside `interval`.
    public func overlap(with interval: DateInterval, now: Date) -> TimeInterval {
        let s = max(start, interval.start)
        let e = min(end(or: now), interval.end)
        return max(0, e.timeIntervalSince(s))
    }

    public var isHomeOffice: Bool { kind == .work && placeID == Place.homeID }
}

/// A business trip: from leaving for the destination until returning.
public struct Trip: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var start: Date
    public var end: Date?
    public var state: EntryState

    public init(id: String, start: Date, end: Date?, state: EntryState) {
        self.id = id
        self.start = start
        self.end = end
        self.state = state
    }
}

// MARK: - Notes

public enum TranscriptState: String, Codable, Sendable {
    case pending, done, failed
}

/// A dictated or typed description. Dictations keep their audio until the transcript is
/// confirmed.
public struct Note: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var date: Date
    /// "de" or "en".
    public var language: String
    public var device: DeviceKind
    /// File name inside the store's audio folder; nil for typed notes or after deletion.
    public var audioFile: String?
    public var duration: TimeInterval?
    public var text: String?
    public var transcriptState: TranscriptState
    public var failureReason: String?
    /// The user looked at the text and accepted it.
    public var confirmed: Bool

    public init(id: String, date: Date, language: String, device: DeviceKind, audioFile: String? = nil,
                duration: TimeInterval? = nil, text: String? = nil, transcriptState: TranscriptState,
                failureReason: String? = nil, confirmed: Bool = false) {
        self.id = id
        self.date = date
        self.language = language
        self.device = device
        self.audioFile = audioFile
        self.duration = duration
        self.text = text
        self.transcriptState = transcriptState
        self.failureReason = failureReason
        self.confirmed = confirmed
    }
}

// MARK: - Identifiers

public enum WaybookID {
    /// 12 hex characters: short enough for the log file, collision-free in practice.
    public static func make() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
    }
}

extension Date {
    /// Event times are kept to whole seconds so JSON round trips compare equal.
    public var wholeSeconds: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down)) }
}
