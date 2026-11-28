import CoreLocation
import Foundation
import WaybookKit

/// Optional coarse track on the watch, only while working, on a trip or on holiday, and only
/// while the phone is out of reach (SPEC 5.2, 9). Off by default: GPS costs the SE 3's battery.
@MainActor
final class WatchTracker: NSObject, CLLocationManagerDelegate {
    static let enabledKey = "trackWithoutPhone"
    private let manager = CLLocationManager()
    private(set) var isRunning = false
    weak var model: WatchModel?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 200
    }

    var isEnabled: Bool {
        get { SharedContainer.defaults.bool(forKey: Self.enabledKey) }
        set {
            SharedContainer.defaults.set(newValue, forKey: Self.enabledKey)
            if newValue && manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            }
        }
    }

    /// Background updates need UIBackgroundModes "location" in Info.plist; setting the flag
    /// without it would crash, so check first.
    private var mayRunInBackground: Bool {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        return modes.contains("location")
    }

    func update(phoneReachable: Bool, busy: Bool) {
        let wanted = isEnabled && !phoneReachable && busy && !WatchJournal.isDemo
        guard wanted != isRunning else { return }
        isRunning = wanted
        if wanted {
            if mayRunInBackground { manager.allowsBackgroundLocationUpdates = true }
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
            if mayRunInBackground { manager.allowsBackgroundLocationUpdates = false }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let points = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 300 }.map {
            TrackPoint(t: $0.timestamp, lat: $0.coordinate.latitude, lon: $0.coordinate.longitude,
                       acc: $0.horizontalAccuracy, speed: $0.speed >= 0 ? $0.speed : nil, device: .watch)
        }
        guard !points.isEmpty else { return }
        Task { @MainActor in
            try? WatchJournal.standard().store().appendTrack(points)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
