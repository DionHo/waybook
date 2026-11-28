import Foundation

/// What a raw event says happened. Raw events are never edited; the timeline is derived
/// from them and the user's corrections are stored separately (`Overrides`).
public enum EventKind: String, Codable, CaseIterable, Sendable {
    /// Start work; `placeID` optional (nil = place not known).
    case startWork
    case startHomeOffice
    case pause
    case resume
    case stop
    case startTrip
    /// During a trip: on the way again (after working at the destination).
    case startTravel
    case endTrip
    /// Geofence; `placeID` required.
    case enterPlace
    case exitPlace
    /// A note was recorded; `noteID` required.
    case note
    /// Trip detection on the phone: left the usual area / came back. Detections, so a
    /// manual trip wins over them.
    case tripDetectedStart
    case tripDetectedEnd
    /// Answer to "Did you drive?": `value` "driver" or "passenger", `refDate` a moment inside
    /// the car leg (legs are derived and may shift a little; a time inside them is stable).
    case driverAnswer
    /// A private holiday starts or ends (SPEC 9); `value` on the start: its title, if given.
    /// Holidays don't touch work segments; they are derived on their own (`Vacations`).
    case vacationStart
    case vacationEnd
}

public struct JournalEvent: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var date: Date
    public var kind: EventKind
    public var device: DeviceKind
    public var placeID: String?
    public var noteID: String?
    public var refDate: Date?
    public var value: String?

    public init(id: String = WaybookID.make(), date: Date, kind: EventKind, device: DeviceKind,
                placeID: String? = nil, noteID: String? = nil, refDate: Date? = nil, value: String? = nil) {
        self.id = id
        self.date = date.wholeSeconds
        self.kind = kind
        self.device = device
        self.placeID = placeID
        self.noteID = noteID
        self.refDate = refDate?.wholeSeconds
        self.value = value
    }

    /// Events from user actions; geofence events and trip detection are detections.
    public var isManual: Bool {
        switch kind {
        case .enterPlace, .exitPlace, .tripDetectedStart, .tripDetectedEnd: return false
        default: return true
        }
    }
}

extension Array where Element == JournalEvent {
    /// Stable order: by time, then id, so every device derives the same timeline.
    public func chronological() -> [JournalEvent] {
        sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
    }
}
