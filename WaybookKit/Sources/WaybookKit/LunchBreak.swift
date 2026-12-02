import Foundation

/// A lunch break nobody recorded (SPEC 6.2): the geofence can't see a canteen inside the work
/// site, so a day of work without a break gets one at the usual time, as a detected entry to
/// confirm, move or delete. Without it the employer version turns that time into a policy
/// break "you worked", which isn't true.
public enum LunchBreak {
    public static func id(for day: DayKey) -> String { "lunch-\(day)" }

    /// The break for `day`, or nil. It needs work all through the lunch time and half an hour
    /// either side, no break or private time from 90 minutes before to two hours after, and at
    /// least 6 h of work that day; on a running day it waits until half an hour after the
    /// break would end.
    public static func proposal(day: DayKey, timeline: Timeline, startMinutes: Int, length: TimeInterval,
                                calendar: WaybookCalendar, now: Date) -> Segment? {
        guard length > 0 else { return nil }
        let start = calendar.date(day, hour: startMinutes / 60, minute: startMinutes % 60)
        let end = start.addingTimeInterval(length)
        guard now >= end.addingTimeInterval(30 * 60) else { return nil }
        let di = calendar.dayInterval(day)
        let segs = timeline.segments(overlapping: di, now: now)
        let quiet = DateInterval(start: start.addingTimeInterval(-90 * 60), end: end.addingTimeInterval(2 * 3600))
        if segs.contains(where: { ($0.kind == .break || $0.kind == .private)
                                    && $0.start < quiet.end && $0.end(or: now) > quiet.start }) {
            return nil
        }
        guard covered(DateInterval(start: start.addingTimeInterval(-30 * 60), end: end.addingTimeInterval(30 * 60)),
                      by: segs.filter { $0.kind == .work }, now: now),
              timeline.totals(in: di, now: now).active >= 6 * 3600 else { return nil }
        let host = segs.first { $0.kind == .work && $0.start <= start && $0.end(or: now) > start }
        return Segment(id: id(for: day), start: start, end: end, kind: .break, placeID: host?.placeID,
                       state: .detected, source: .phone)
    }

    /// Whether the segments leave no gap in `interval`.
    static func covered(_ interval: DateInterval, by segments: [Segment], now: Date) -> Bool {
        var cursor = interval.start
        for s in segments.sorted(by: { $0.start < $1.start }) where s.end(or: now) > cursor {
            if s.start > cursor { return false }
            cursor = s.end(or: now)
            if cursor >= interval.end { return true }
        }
        return cursor >= interval.end
    }
}

extension PolicySet {
    /// The minimum break set in the app over policy.yaml's: it replaces the first rule's
    /// minimum (usually after 6 h), and no later rule asks for less.
    public func withMinimumBreak(_ minutes: Int?) -> PolicySet {
        guard let minutes, minutes > 0 else { return self }
        let m = TimeInterval(minutes * 60)
        var copy = self
        copy.policies = policies.map { policy in
            var p = policy
            let rules = p.breaks.sorted { $0.after < $1.after }
            p.breaks = rules.isEmpty
                ? [(after: 6 * 3600, min: m)]
                : rules.enumerated().map { i, r in (after: r.after, min: i == 0 ? m : max(r.min, m)) }
            return p
        }
        return copy
    }
}
