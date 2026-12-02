import MapKit
import SwiftUI
import WaybookKit

/// The day's route and the places. Map tiles come from Apple; the track itself is drawn on
/// the device and not sent anywhere.
struct TrackMap: View {
    let points: [TrackPoint]
    let places: [Place]

    /// A polyline needs no more than a few hundred vertices to look right.
    private var coordinates: [CLLocationCoordinate2D] {
        let step = max(1, points.count / 400)
        return stride(from: 0, to: points.count, by: step).map {
            CLLocationCoordinate2D(latitude: points[$0].lat, longitude: points[$0].lon)
        }
    }

    var body: some View {
        Map(initialPosition: .automatic) {
            MapPolyline(coordinates: coordinates)
                .stroke(.blue, lineWidth: 4)
            ForEach(places) { place in
                Marker(place.name, systemImage: place.kind.symbol,
                       coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }
}

/// All places and the spots that might become one (month review, SPEC 7.2). Tap to name or
/// correct; a place's editor moves it by tapping its map.
struct PlacesMapView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection: String?
    @State private var editing: Place?

    var body: some View {
        Map(initialPosition: .automatic, selection: $selection) {
            ForEach(model.places) { place in
                let center = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
                ForEach(place.circles.indices, id: \.self) { i in
                    let circle = place.circles[i]
                    MapCircle(center: CLLocationCoordinate2D(latitude: circle.latitude, longitude: circle.longitude),
                              radius: circle.radius)
                        .foregroundStyle(.blue.opacity(0.15))
                }
                Marker(place.name, systemImage: place.kind.symbol, coordinate: center)
                    .tint(.blue)
                    .tag("place:" + place.id)
            }
            ForEach(model.spots) { spot in
                Marker(spot.town.map { String(localized: "near \($0)") } ?? String(localized: "Unnamed place"),
                       systemImage: "questionmark",
                       coordinate: CLLocationCoordinate2D(latitude: spot.lat, longitude: spot.lon))
                    .tint(.orange)
                    .tag("spot:" + spot.id)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .navigationTitle("Places")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Text("Orange: places you keep coming back to. Tap one to name it.")
                .font(.footnote)
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(.thinMaterial)
        }
        .onChange(of: selection) { _, value in
            guard let value else { return }
            if value.hasPrefix("place:"), let place = model.places.first(where: { "place:" + $0.id == value }) {
                editing = place
            } else if value.hasPrefix("spot:"), let spot = model.spots.first(where: { "spot:" + $0.id == value }) {
                editing = Place(id: WaybookID.make(), name: "", kind: .workSite, latitude: spot.lat, longitude: spot.lon)
            }
            selection = nil
        }
        .sheet(item: $editing) { place in
            NavigationStack { PlaceEditor(place: place) }
        }
    }
}
