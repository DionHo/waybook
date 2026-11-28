import Foundation
@testable import WaybookKit

let berlin = TimeZone(identifier: "Europe/Berlin")!
let cal = WaybookCalendar(timeZone: berlin)

/// "2026-11-17 08:31" in Berlin time.
func t(_ s: String) -> Date {
    let p = s.split(separator: " ")
    let day = DayKey(String(p[0]))!
    let hm = p[1].split(separator: ":").map { Int($0)! }
    return cal.date(day, hour: hm[0], minute: hm[1])
}

let office = Place(id: Place.officeID, name: "Office", kind: .workSite, latitude: 52.3759, longitude: 9.7320)
let home = Place(id: Place.homeID, name: "Home", kind: .home, latitude: 52.40, longitude: 9.70)
let customer = Place(id: "cust-wob", name: "Customer Wolfsburg", kind: .customer, latitude: 52.4231, longitude: 10.7865, radius: 200)
let allPlaces = [office, home, customer]

func ev(_ time: String, _ kind: EventKind, place: String? = nil, device: DeviceKind = .phone, id: String? = nil) -> JournalEvent {
    JournalEvent(id: id ?? WaybookID.make(), date: t(time), kind: kind, device: device, placeID: place)
}

func build(_ events: [JournalEvent], now: String) -> DerivedTimeline {
    TimelineBuilder(places: allPlaces, calendar: cal).build(events, now: t(now))
}

func hours(_ seconds: TimeInterval) -> Double { (seconds / 36).rounded() / 100 }

func minutes(_ seconds: TimeInterval) -> Int { Int((seconds / 60).rounded()) }
