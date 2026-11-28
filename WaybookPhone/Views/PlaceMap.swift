import MapKit
import SwiftUI
import WaybookKit

/// A map with the place's circle; tapping moves the place there.
struct PlaceMap: View {
    @Binding var place: Place
    @State private var position: MapCameraPosition = .automatic

    private var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
    }

    private var hasPosition: Bool { place.latitude != 0 || place.longitude != 0 }

    var body: some View {
        MapReader { proxy in
            Map(position: $position) {
                if hasPosition {
                    MapCircle(center: center, radius: place.radius)
                        .foregroundStyle(.tint.opacity(0.2))
                        .stroke(.tint, lineWidth: 2)
                    Marker(place.name.isEmpty ? String(localized: "Place") : place.name,
                           systemImage: place.kind.symbol, coordinate: center)
                }
                UserAnnotation()
            }
            .onTapGesture { point in
                if let coordinate = proxy.convert(point, from: .local) {
                    place.latitude = coordinate.latitude
                    place.longitude = coordinate.longitude
                }
            }
        }
        .onAppear { recenter() }
        .onChange(of: hasPosition) { _, _ in recenter() }
    }

    private func recenter() {
        guard hasPosition else {
            position = .userLocation(fallback: .automatic)
            return
        }
        position = .region(MKCoordinateRegion(center: center, latitudinalMeters: 1200, longitudinalMeters: 1200))
    }
}
