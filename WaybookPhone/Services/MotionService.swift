import CoreMotion
import Foundation
import WaybookKit

/// Reads Core Motion's activity history (the system records it anyway and keeps 7 days),
/// so no sensor runs on Waybook's account. The samples of a trip are copied into the store
/// when it ends, so the trip can be re-analysed later.
final class MotionService {
    private let manager = CMMotionActivityManager()

    var isAvailable: Bool { CMMotionActivityManager.isActivityAvailable() }

    func samples(from start: Date, to end: Date) async -> [MotionSample] {
        guard isAvailable, end > start else { return [] }
        return await withCheckedContinuation { continuation in
            manager.queryActivityStarting(from: start, to: end, to: .main) { activities, _ in
                let list = activities ?? []
                var out: [MotionSample] = []
                for (i, a) in list.enumerated() {
                    let next = i + 1 < list.count ? list[i + 1].startDate : end
                    guard next > a.startDate else { continue }
                    out.append(MotionSample(start: a.startDate, end: next, kind: Self.kind(a),
                                            confidence: a.confidence.rawValue))
                }
                continuation.resume(returning: out)
            }
        }
    }

    private static func kind(_ a: CMMotionActivity) -> MotionKind {
        if a.automotive { return .automotive }
        if a.cycling { return .cycling }
        if a.running { return .running }
        if a.walking { return .walking }
        if a.stationary { return .stationary }
        return .unknown
    }
}
