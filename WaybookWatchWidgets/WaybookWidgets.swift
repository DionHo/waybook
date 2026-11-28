import AppIntents
import SwiftUI
import WaybookKit
import WidgetKit

@main
struct WaybookWidgets: WidgetBundle {
    var body: some Widget {
        StatusWidget()
    }
}

struct StatusEntry: TimelineEntry {
    let date: Date
    let status: WatchStatus
    let groupAvailable: Bool
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        let journal = WatchJournal.standard()
        return StatusEntry(date: Date(), status: .empty(calendar: journal.calendar, now: Date()), groupAvailable: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(current())
    }

    func getTimeline(in context: Context, completion: @escaping (WidgetKit.Timeline<StatusEntry>) -> Void) {
        let entry = current()
        // Timers tick by themselves; the reload is for day changes and missed updates.
        completion(WidgetKit.Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(15 * 60))))
    }

    private func current() -> StatusEntry {
        let journal = WatchJournal.standard()
        return StatusEntry(date: journal.now, status: journal.status(), groupAvailable: SharedContainer.isAvailable)
    }
}

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WaybookStatus", provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Waybook")
        .description("Work status and today's hours, with Start/Stop and Dictate.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .accessoryCorner])
    }
}

struct StatusWidgetView: View {
    let entry: StatusEntry
    @Environment(\.widgetFamily) private var family

    private var status: WatchStatus { entry.status }
    private var today: TimeInterval { status.today(at: entry.date) }

    var body: some View {
        content
            .widgetURL(URL(string: "waybook://open"))
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryRectangular: rectangular
        case .accessoryInline:
            Label {
                Text("Work ") + todayText
            } icon: {
                Image(systemName: "briefcase.fill")
            }
        case .accessoryCorner:
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .widgetAccentable()
                .widgetLabel { todayText }
        default:
            Gauge(value: min(today, 8 * 3600), in: 0...(8 * 3600)) {
                Image(systemName: symbol)
            } currentValueLabel: {
                Text(Fmt.duration(today))
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .widgetAccentable()
                Spacer(minLength: 0)
                if let current = status.current {
                    Text(current.start, style: .timer)
                        .font(.footnote.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 52)
                }
            }
            Group {
                if entry.groupAvailable {
                    Text("Today ") + todayText + Text(" · Week \(Fmt.duration(status.week(at: entry.date)))")
                } else {
                    Text("Open Waybook once")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            HStack(spacing: 6) {
                Button(intent: ToggleWorkIntent()) {
                    Label(status.current == nil ? "Start" : "Stop",
                          systemImage: status.current == nil ? "play.fill" : "stop.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                Button(intent: DictateIntent()) {
                    Label("Dictate", systemImage: "mic.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// Today's total; ticks by itself while working.
    private var todayText: Text {
        if let ref = status.todayTimerReference {
            return Text(ref, style: .timer)
        }
        return Text(Fmt.duration(today))
    }

    private var symbol: String {
        guard let current = status.current else { return "briefcase" }
        if current.isHomeOffice { return "house.fill" }
        return current.kind.symbol
    }

    private var title: String {
        guard let current = status.current else {
            return status.tripActive ? String(localized: "Business trip") : String(localized: "Not working")
        }
        switch current.kind {
        case .work:
            if current.isHomeOffice { return String(localized: "Home office") }
            return status.placeName(current.placeID) ?? String(localized: "Work")
        case .travel: return String(localized: "Travel")
        case .break: return String(localized: "Break")
        case .private: return String(localized: "Private")
        }
    }
}
