import MapKit
import SwiftUI
import WaybookKit

/// A map with the place's circles; tapping moves the selected circle there.
struct PlaceMap: View {
    @Binding var place: Place
    /// Index into `place.circles`: 0 is the main circle.
    @Binding var selected: Int
    @State private var position: MapCameraPosition = .automatic

    private var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
    }

    private var hasPosition: Bool { place.latitude != 0 || place.longitude != 0 }

    var body: some View {
        MapReader { proxy in
            Map(position: $position) {
                if hasPosition {
                    ForEach(place.circles.indices, id: \.self) { i in
                        let circle = place.circles[i]
                        MapCircle(center: CLLocationCoordinate2D(latitude: circle.latitude, longitude: circle.longitude),
                                  radius: circle.radius)
                            .foregroundStyle(.tint.opacity(i == selected ? 0.25 : 0.1))
                            .stroke(.tint, lineWidth: i == selected ? 3 : 1)
                    }
                    Marker(place.name.isEmpty ? String(localized: "Place") : place.name,
                           systemImage: place.kind.symbol, coordinate: center)
                }
                UserAnnotation()
            }
            .onTapGesture { point in
                guard let coordinate = proxy.convert(point, from: .local) else { return }
                var circle = place.circles[min(selected, place.circles.count - 1)]
                circle.latitude = coordinate.latitude
                circle.longitude = coordinate.longitude
                place.setCircle(min(selected, place.circles.count - 1), to: circle)
            }
        }
        .onAppear { recenter() }
        .onChange(of: hasPosition) { _, _ in recenter() }
        .onChange(of: place.circles.count) { _, _ in recenter() }
    }

    /// All circles in view.
    private func recenter() {
        guard hasPosition else {
            position = .userLocation(fallback: .automatic)
            return
        }
        let metresPerDegree = 111_320.0
        var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0
        for c in place.circles {
            let dLat = c.radius / metresPerDegree
            let dLon = c.radius / (metresPerDegree * max(0.1, cos(c.latitude * .pi / 180)))
            minLat = min(minLat, c.latitude - dLat)
            maxLat = max(maxLat, c.latitude + dLat)
            minLon = min(minLon, c.longitude - dLon)
            maxLon = max(maxLon, c.longitude + dLon)
        }
        let span = MKCoordinateSpan(latitudeDelta: max(0.01, (maxLat - minLat) * 1.4),
                                    longitudeDelta: max(0.01, (maxLon - minLon) * 1.4))
        position = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                                                             longitude: (minLon + maxLon) / 2),
                                              span: span))
    }
}
