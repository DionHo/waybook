import CoreLocation
import Foundation
import WaybookKit

/// Geofences for the user's places, visits and significant moves all day (cheap), and
/// detailed GPS only while a business trip or a holiday runs. All of these keep working while the app is
/// not running: iOS relaunches it in the background. Positions are only used on the device;
/// nothing is sent anywhere.
@MainActor
final class LocationService: NSObject, ObservableObject {
    @Published private(set) var authorization: CLAuthorizationStatus

    /// (place id, entered?, time of the crossing)
    var onRegionEvent: ((String, Bool, Date) -> Void)?
    var onLocations: (([CLLocation]) -> Void)?
    var onVisit: ((CLVisit) -> Void)?

    private let manager = CLLocationManager()
    private var locationRequests: [CheckedContinuation<CLLocation?, Never>] = []
    private(set) var isTracking = false
    private var trackingPaused = false
    private var tripTracking = false
    private var vacationTracking = false
    private var vacationPrecise = true
    /// Circles we are inside ("placeID" for the main one, "placeID#2" for further ones), kept
    /// across background relaunches: a place is only left once no circle of it holds us.
    private var insideCircles: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "insideCircles") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "insideCircles") }
    }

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

    /// Monitors every circle of home and the workplaces (iOS allows 20 in all); stops regions
    /// that no longer belong to one.
    func monitor(places: [Place]) {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let wanted = places.filter { $0.kind == .home || $0.kind.isWorkplace }
        let regions = wanted.flatMap { place in
            place.circles.enumerated().map { index, circle in
                CLCircularRegion(center: CLLocationCoordinate2D(latitude: circle.latitude, longitude: circle.longitude),
                                 radius: min(max(circle.radius, 100), manager.maximumRegionMonitoringDistance),
                                 identifier: index == 0 ? place.id : "\(place.id)#\(index + 1)")
            }
        }
        let ids = Set(regions.map(\.identifier))
        for region in manager.monitoredRegions where !ids.contains(region.identifier) {
            manager.stopMonitoring(for: region)
        }
        insideCircles = insideCircles.intersection(ids)
        for region in regions {
            region.notifyOnEntry = true
            region.notifyOnExit = true
            if let existing = manager.monitoredRegions.first(where: { $0.identifier == region.identifier }) as? CLCircularRegion,
               existing.center.latitude == region.center.latitude, existing.center.longitude == region.center.longitude,
               existing.radius == region.radius {
                continue
            }
            manager.startMonitoring(for: region)
        }
    }

    private static func placeID(ofRegion id: String) -> String {
        id.split(separator: "#", maxSplits: 1).first.map(String.init) ?? id
    }

    /// Moving between overlapping circles of one site neither leaves nor re-enters it.
    private func regionCrossed(_ id: String, entered: Bool, at date: Date) {
        let place = Self.placeID(ofRegion: id)
        var inside = insideCircles
        let wasThere = inside.contains { Self.placeID(ofRegion: $0) == place }
        if entered { inside.insert(id) } else { inside.remove(id) }
        insideCircles = inside
        let isThere = inside.contains { Self.placeID(ofRegion: $0) == place }
        if entered && !wasThere {
            onRegionEvent?(place, true, date)
        } else if !entered && !isThere {
            onRegionEvent?(place, false, date)
        }
    }

    /// Visits and significant location changes: the all-day, low-power layer that notices
    /// leaving the usual area and proposes new places.
    func startBackgroundMonitoring() {
        guard manager.authorizationStatus == .authorizedAlways else { return }
        manager.startMonitoringVisits()
        manager.startMonitoringSignificantLocationChanges()
    }

    /// Detailed GPS for a business trip. iOS pauses it while standing still (a day at the
    /// customer); a visit or significant move resumes it.
    func setTripTracking(_ on: Bool) {
        tripTracking = on
        applyTracking()
    }

    /// The holiday track (SPEC 9): days long, so less precise than a trip's unless asked.
    /// Also on days off while far from home (SPEC 9.2).
    func setVacationTracking(_ on: Bool, precise: Bool) {
        // Asked on every fix while away: only a change reconfigures the manager.
        guard on != vacationTracking || precise != vacationPrecise else { return }
        vacationTracking = on
        vacationPrecise = precise
        applyTracking()
    }

    /// A trip's settings win while both run.
    private func applyTracking() {
        guard tripTracking || vacationTracking else {
            guard isTracking else { return }
            isTracking = false
            trackingPaused = false
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
            manager.distanceFilter = kCLDistanceFilterNone
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            return
        }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.pausesLocationUpdatesAutomatically = true
        if tripTracking {
            manager.activityType = .otherNavigation
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            manager.distanceFilter = 30
        } else {
            manager.activityType = .other
            manager.desiredAccuracy = vacationPrecise ? kCLLocationAccuracyNearestTenMeters : kCLLocationAccuracyHundredMeters
            manager.distanceFilter = vacationPrecise ? 25 : 100
        }
        guard !isTracking else { return }
        isTracking = true
        trackingPaused = false
        manager.startUpdatingLocation()
    }

    fileprivate func resumeTrackingIfPaused() {
        guard isTracking, trackingPaused else { return }
        trackingPaused = false
        manager.startUpdatingLocation()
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
        Task { @MainActor in self.regionCrossed(id, entered: true, at: date) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let id = region.identifier
        let date = Date()
        Task { @MainActor in self.regionCrossed(id, entered: false, at: date) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if status == .authorizedAlways { self.startBackgroundMonitoring() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in
            self.finishRequests(last)
            self.onLocations?(locations)
            self.resumeTrackingIfPaused()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        Task { @MainActor in
            self.onVisit?(visit)
            if visit.departureDate != .distantFuture { self.resumeTrackingIfPaused() }
        }
    }

    nonisolated func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        Task { @MainActor in self.trackingPaused = true }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finishRequests(nil) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        let id = region?.identifier ?? "?"
        Task { @MainActor in AppModel.shared.message = "Geofence for \(id) failed: \(error.localizedDescription)" }
    }
}
