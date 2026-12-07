import Foundation

/// When to ask for a dictation (SPEC 5.4), with the limits that keep it from nagging.
public struct PromptSettings: Codable, Equatable, Sendable {
    /// The reminders as a whole; off unless the user turns them on (owner's wish,
    /// 2026-12-07). A new key, so settings saved before it start off too.
    public var enabled: Bool = false
    public var workEndEnabled: Bool = true
    public var noteGapEnabled: Bool = true
    /// Ask after this much work without a note.
    public var noteGap: TimeInterval = 3 * 3600

    /// The choices for `noteGap` (20 min to 8 h, the owner's range): finer where a few
    /// minutes matter.
    public static let noteGapSteps: [TimeInterval] = [20, 30, 45, 60, 90, 120, 150, 180, 240, 300, 360, 420, 480]
        .map { TimeInterval($0 * 60) }

    /// The next longer choice, nil at the longest.
    public static func longerNoteGap(than gap: TimeInterval) -> TimeInterval? { noteGapSteps.first { $0 > gap } }

    /// The next shorter choice, nil at the shortest.
    public static func shorterNoteGap(than gap: TimeInterval) -> TimeInterval? { noteGapSteps.last { $0 < gap } }
    /// No work-end prompt if you dictated within this time before stopping.
    public var recentNote: TimeInterval = 3600
    /// A work end at or after this hour is asked about the next morning instead.
    public var lateHour: Int = 20
    public var morningHour: Int = 8
    /// "Not today": no prompts before this date.
    public var mutedUntil: Date?

    public init() {}

    /// Tolerant: keys added in later versions fall back to their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PromptSettings()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        workEndEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .workEndEnabled)) ?? d.workEndEnabled
        noteGapEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .noteGapEnabled)) ?? d.noteGapEnabled
        noteGap = (try? c.decodeIfPresent(TimeInterval.self, forKey: .noteGap)) ?? d.noteGap
        recentNote = (try? c.decodeIfPresent(TimeInterval.self, forKey: .recentNote)) ?? d.recentNote
        lateHour = (try? c.decodeIfPresent(Int.self, forKey: .lateHour)) ?? d.lateHour
        morningHour = (try? c.decodeIfPresent(Int.self, forKey: .morningHour)) ?? d.morningHour
        mutedUntil = try? c.decodeIfPresent(Date.self, forKey: .mutedUntil)
    }
}

public enum WorkEndPrompt: Equatable, Sendable {
    case now
    case at(Date)
    case skip
}

public enum PromptPlanner {
    public static func workEnd(endedAt: Date, lastNoteAt: Date?, settings: PromptSettings,
                               calendar: WaybookCalendar, now: Date) -> WorkEndPrompt {
        guard settings.enabled, settings.workEndEnabled else { return .skip }
        if let muted = settings.mutedUntil, muted > now { return .skip }
        if let last = lastNoteAt, last <= endedAt.addingTimeInterval(60),
           endedAt.timeIntervalSince(last) < settings.recentNote {
            return .skip
        }
        if calendar.minutesSinceMidnight(endedAt) >= settings.lateHour * 60 {
            let tomorrow = calendar.adding(days: 1, to: calendar.dayKey(endedAt))
            return .at(calendar.date(tomorrow, hour: settings.morningHour))
        }
        return .now
    }

    /// When the "3 h without a note" prompt should fire for the running segment, or nil.
    /// Counting starts at the later of: start of the running stretch, last note, last time
    /// this prompt fired.
    public static func noteGap(current: Segment?, lastNoteAt: Date?, lastPromptAt: Date?,
                               settings: PromptSettings, calendar: WaybookCalendar, now: Date) -> Date? {
        guard settings.enabled, settings.noteGapEnabled, let current, current.kind.isActive else { return nil }
        let base = [current.start, lastNoteAt, lastPromptAt].compactMap { $0 }.max()!
        var date = base.addingTimeInterval(settings.noteGap)
        if date < now { date = now.addingTimeInterval(60) }
        if let muted = settings.mutedUntil, muted > date { return nil }
        if calendar.dayKey(date) != calendar.dayKey(current.start) { return nil }
        if calendar.minutesSinceMidnight(date) >= settings.lateHour * 60 { return nil }
        return date
    }

    /// "Not today": until the next morning.
    public static func muteUntil(after now: Date, settings: PromptSettings, calendar: WaybookCalendar) -> Date {
        calendar.date(calendar.adding(days: 1, to: calendar.dayKey(now)), hour: max(0, settings.morningHour - 1))
    }
}

extension Overrides {
    /// Applies edits one after another, re-resolving the timeline in between so later edits
    /// see the earlier ones. Edits that fail are skipped and returned with their error.
    public func applying(_ edits: [TimelineEdit], derived: DerivedTimeline,
                         now: Date) -> (overrides: Overrides, failures: [(TimelineEdit, Error)]) {
        var result = self
        var failures: [(TimelineEdit, Error)] = []
        for edit in edits {
            let timeline = Timeline(derived: derived, overrides: result)
            var attempt = result
            do {
                try attempt.apply(edit, to: timeline, now: now)
                result = attempt
            } catch {
                failures.append((edit, error))
            }
        }
        return (result, failures)
    }
}
