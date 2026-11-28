import ActivityKit
import SwiftUI
import WidgetKit

@main
struct WaybookPhoneWidgets: WidgetBundle {
    var body: some Widget {
        WorkLiveActivity()
    }
}

struct WorkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkActivityAttributes.self) { context in
            LockScreenView(state: context.state)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.35))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(context.state.title).lineLimit(1)
                    } icon: {
                        Image(systemName: context.state.symbol)
                    }
                    .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.since, style: .timer)
                        .font(.headline.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 70)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let ref = context.state.todayReference {
                        HStack {
                            Text("Today")
                            Text(ref, style: .timer).monospacedDigit()
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.symbol)
            } compactTrailing: {
                Text(context.state.since, style: .timer)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: context.state.symbol)
            }
        }
    }
}

struct LockScreenView: View {
    let state: WorkActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: state.symbol)
                .font(.title2)
                .foregroundStyle(state.isBreak ? Color.gray : Color.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title)
                    .font(.headline)
                    .lineLimit(1)
                if let ref = state.todayReference {
                    HStack(spacing: 4) {
                        Text("Today")
                        Text(ref, style: .timer).monospacedDigit()
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(state.since, style: .timer)
                .font(.title2.monospacedDigit().weight(.semibold))
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
        }
    }
}
