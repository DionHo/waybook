import SwiftUI
import WidgetKit

@main
struct WaybookWidgets: WidgetBundle {
    var body: some Widget {
        StatusWidget()
    }
}

struct StatusEntry: TimelineEntry {
    let date: Date
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry { StatusEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(StatusEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        completion(Timeline(entries: [StatusEntry(date: Date())], policy: .never))
    }
}

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WaybookStatus", provider: StatusProvider()) { _ in
            Text("Waybook")
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Waybook")
        .description("Work status and today's hours.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .accessoryCorner])
    }
}
