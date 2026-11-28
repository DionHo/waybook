import ActivityKit
import Foundation
import WaybookKit

/// Keeps one Live Activity in step with what is running. iOS only lets an app *start* a
/// Live Activity while it is in front; a start detected in the background (geofence) shows
/// up the next time the app is opened. Updates and the end work from the background.
@MainActor
final class LiveActivityController {
    private var lastState: WorkActivityAttributes.ContentState?

    func update(running: Segment?, title: String, todayReference: Date?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard let running, running.kind == .work || running.kind == .travel || running.kind == .break else {
            end()
            return
        }
        let state = WorkActivityAttributes.ContentState(
            title: title, symbol: running.isHomeOffice ? "house.fill" : (running.transport?.symbol ?? running.kind.symbol),
            since: running.start, todayReference: todayReference, isBreak: running.kind == .break)
        guard state != lastState else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        if let activity = Activity<WorkActivityAttributes>.activities.first {
            lastState = state
            Task { await activity.update(content) }
        } else if (try? Activity.request(attributes: WorkActivityAttributes(), content: content, pushType: nil)) != nil {
            lastState = state
        }
    }

    private func end() {
        lastState = nil
        for activity in Activity<WorkActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
