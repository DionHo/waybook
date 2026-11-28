import CoreLocation
import Foundation
import WaybookKit

/// Geofences for the user's places. Region monitoring keeps working while the app is not
/// running: iOS relaunches it in the background for each crossing. Positions are only used
/// on the device; nothing is sent anywhere.
@MainActor
final class LocationService: NSObject, ObservableObject {
    @Published private(set) var authorization: CLAuthorizationStatus

    /// (place id, entered?, time of the crossing)
    var onRegionEvent: ((String, Bool, Date) -> Void)?

    private let manager = CLLocationManager()
    private var locationRequests: [CheckedContinuation<CLLocation?, Never>] = []

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    var canMonitorInBackground: Bool { authorization == .authorizedAlways }

    /// Asks for "While Using" first, then "Always" (iOS only offers Always as a second step).
    func requestPermission() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        default: break
        }
    }

    /// Monitors home and every workplace; stops regions that no longer belong to a place.
    func monitor(places: [Place]) {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let wanted = places.filter { $0.kind == .home || $0.kind.isWorkplace }
        let ids = Set(wanted.map(\.id))
        for region in manager.monitoredRegions where !ids.contains(region.identifier) {
            manager.stopMonitoring(for: region)
        }
        for place in wanted {
            let radius = min(max(place.radius, 100), manager.maximumRegionMonitoringDistance)
            let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                                          radius: radius, identifier: place.id)
            region.notifyOnEntry = true
            region.notifyOnExit = true
            if let existing = manager.monitoredRegions.first(where: { $0.identifier == place.id }) as? CLCircularRegion,
               existing.center.latitude == region.center.latitude, existing.center.longitude == region.center.longitude,
               existing.radius == region.radius {
                continue
            }
            manager.startMonitoring(for: region)
        }
    }

    /// One position fix, e.g. to set a place to "here".
    func currentLocation() async -> CLLocation? {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        return await withCheckedContinuation { continuation in
            locationRequests.append(continuation)
            manager.requestLocation()
        }
    }

    private func finishRequests(_ location: CLLocation?) {
        let pending = locationRequests
        locationRequests = []
        for c in pending { c.resume(returning: location) }
    }
}

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let id = region.identifier
        let date = Date()
        Task { @MainActor in self.onRegionEvent?(id, true, date) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let id = region.identifier
        let date = Date()
        Task { @MainActor in self.onRegionEvent?(id, false, date) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in self.authorization = status }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.finishRequests(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finishRequests(nil) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        let id = region?.identifier ?? "?"
        Task { @MainActor in AppModel.shared.message = "Geofence for \(id) failed: \(error.localizedDescription)" }
    }
}
