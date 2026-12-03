import Foundation

/// A change the user makes to the timeline. Applied to `Overrides`, never to raw events.
public enum TimelineEdit: Equatable, Sendable {
    /// Accept detected segments as they are.
    case confirm([String])
    /// Replace a segment with a changed copy (same id).
    case update(Segment)
    case delete(String)
    /// A new segment the user typed in (or a log import created).
    case add(Segment)
    case split(id: String, at: Date)
    case mergeWithNext(id: String)
    case confirmTrip(String)
    case updateTrip(Trip)
    case deleteTrip(String)
    case addTrip(Trip)
}

public enum TimelineEditError: Error, Equatable {
    case unknownSegment(String)
    /// Running segments are changed by stopping them, not by editing (a later stop event
    /// would otherwise have nothing to close).
    case segmentIsRunning(String)
    case splitOutsideSegment
    case nothingToMerge
}

extension Overrides {
    public mutating func apply(_ edit: TimelineEdit, to timeline: Timeline, now: Date) throws {
        func find(_ id: String) throws -> Segment {
            guard let seg = timeline.segments.first(where: { $0.id == id }) else {
                throw TimelineEditError.unknownSegment(id)
            }
            return seg
        }
        func finished(_ id: String) throws -> Segment {
            let seg = try find(id)
            if seg.isRunning { throw TimelineEditError.segmentIsRunning(id) }
            return seg
        }

        switch edit {
        case .confirm(let ids):
            for id in ids {
                guard let seg = timeline.segments.first(where: { $0.id == id }), !seg.isRunning,
                      seg.state == .detected else { continue }
                var copy = seg
                copy.id = materializeIfPiece(id, timeline: timeline)
                copy.state = .confirmed
                copy.updatedAt = now
                segments[copy.id] = copy
            }
        case .update(let new):
            _ = try finished(new.id)
            guard let end = new.end, end > new.start else { throw TimelineEditError.splitOutsideSegment }
            _ = end
            var copy = new
            copy.id = materializeIfPiece(new.id, timeline: timeline)
            copy.state = .edited
            copy.updatedAt = now
            segments[copy.id] = copy
        case .delete(let id):
            _ = try finished(id)
            remove(materializeIfPiece(id, timeline: timeline))
        case .add(let seg):
            var copy = seg
            if copy.id.isEmpty || timeline.segments.contains(where: { $0.id == copy.id }) {
                copy.id = "u" + WaybookID.make()
            }
            copy.updatedAt = now
            segments[copy.id] = copy
        case .split(let id, let date):
            let seg = try finished(id)
            guard let end = seg.end, date > seg.start, date < end else { throw TimelineEditError.splitOutsideSegment }
            remove(materializeIfPiece(id, timeline: timeline))
            var first = seg, second = seg
            first.id = "u" + WaybookID.make()
            first.end = date
            second.id = "u" + WaybookID.make()
            second.start = date
            for var part in [first, second] {
                part.state = .edited
                part.updatedAt = now
                segments[part.id] = part
            }
        case .mergeWithNext(let id):
            let seg = try finished(id)
            guard let index = timeline.segments.firstIndex(where: { $0.id == id }),
                  index + 1 < timeline.segments.count else { throw TimelineEditError.nothingToMerge }
            let next = timeline.segments[index + 1]
            if next.isRunning { throw TimelineEditError.segmentIsRunning(next.id) }
            remove(materializeIfPiece(id, timeline: timeline))
            remove(materializeIfPiece(next.id, timeline: timeline))
            var merged = seg
            merged.id = "u" + WaybookID.make()
            merged.end = max(seg.end!, next.end!)
            merged.state = .edited
            merged.updatedAt = now
            segments[merged.id] = merged
        case .confirmTrip(let id):
            guard var trip = timeline.trips.first(where: { $0.id == id }) else { return }
            trip.state = .confirmed
            trips[id] = trip
        case .updateTrip(let trip):
            var copy = trip
            copy.state = .edited
            trips[trip.id] = copy
        case .deleteTrip(let id):
            trips[id] = nil
            deletedTrips.insert(id)
        case .addTrip(let trip):
            var copy = trip
            if copy.id.isEmpty { copy.id = "u" + WaybookID.make() }
            copy.state = .edited
            trips[copy.id] = copy
        }
    }

    /// Removes a segment whether it was derived or the user's own.
    private mutating func remove(_ id: String) {
        segments[id] = nil
        deleted.insert(id)
    }

    /// A piece ("s123.1") exists only because an override cut its segment (derived, or the
    /// user's own work cut by their break). Before
    /// changing one piece, every piece of that segment becomes an override of its own and
    /// the derived original is retired, so the next rebuild can't bring the change back.
    /// Returns the id under which `id` lives from now on (the first piece moves to "s123.0"
    /// because "s123" itself is now marked deleted).
    private mutating func materializeIfPiece(_ id: String, timeline: Timeline) -> String {
        let base = id.split(separator: ".").first.map(String.init) ?? id
        let pieces = timeline.segments.filter { $0.id == base || $0.id.hasPrefix(base + ".") }
        guard pieces.contains(where: { $0.id.contains(".") }) else { return id }
        func newID(_ pieceID: String) -> String { pieceID == base ? base + ".0" : pieceID }
        for piece in pieces {
            let target = newID(piece.id)
            if segments[target] == nil {
                // The visible piece, not the whole override it was cut from.
                var copy = piece
                copy.id = target
                segments[target] = copy
            }
        }
        segments[base] = nil
        deleted.insert(base)
        return newID(id)
    }
}

extension Timeline {
    /// Confirms every open item and trip in `interval` ("Confirm week").
    public func confirmEdits(in interval: DateInterval, now: Date) -> [TimelineEdit] {
        var edits: [TimelineEdit] = [.confirm(openItems(in: interval, now: now).map(\.id))]
        for trip in trips where trip.state == .detected && trip.start < interval.end && (trip.end ?? now) > interval.start {
            edits.append(.confirmTrip(trip.id))
        }
        return edits
    }
}
