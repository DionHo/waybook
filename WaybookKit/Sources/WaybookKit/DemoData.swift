import Foundation

/// The week from the usability walkthrough (docs/usability/walkthrough-week47.md), for the
/// simulator demo mode and screenshots. Wall-clock times in the given calendar's time zone.
public enum DemoData {
    /// Friday of the demo week, 14:20.
    public static func now(calendar: WaybookCalendar) -> Date {
        calendar.date(DayKey(year: 2026, month: 11, day: 20), hour: 14, minute: 20)
    }

    public static let places: [Place] = [
        Place(id: Place.homeID, name: "Home", kind: .home, latitude: 52.4012, longitude: 9.7034, radius: 120),
        Place(id: Place.officeID, name: "Office", kind: .workSite, latitude: 52.3759, longitude: 9.7320, radius: 150),
        Place(id: "site-b", name: "Site B", kind: .workSite, latitude: 52.3311, longitude: 9.8125, radius: 150),
        Place(id: "cust-wob", name: "Customer Wolfsburg", kind: .customer, latitude: 52.4231, longitude: 10.7865, radius: 200),
    ]

    public static func events(calendar: WaybookCalendar) -> [JournalEvent] {
        let monday = DayKey(year: 2026, month: 11, day: 16)
        func at(_ dayOffset: Int, _ h: Int, _ m: Int) -> Date {
            calendar.date(calendar.adding(days: dayOffset, to: monday), hour: h, minute: m)
        }
        var n = 0
        func e(_ d: Int, _ h: Int, _ m: Int, _ kind: EventKind, _ place: String? = nil,
               _ device: DeviceKind = .phone, note: String? = nil) -> JournalEvent {
            n += 1
            return JournalEvent(id: String(format: "demo%08d", n), date: at(d, h, m), kind: kind,
                                device: device, placeID: place, noteID: note)
        }
        let all = [
            // Monday: office, detected by geofence, lunch outside.
            e(0, 7, 58, .enterPlace, "office"), e(0, 12, 5, .exitPlace, "office"),
            e(0, 12, 50, .enterPlace, "office"), e(0, 17, 12, .exitPlace, "office"),
            e(0, 17, 20, .note, nil, .watch, note: "demo-n1"),
            // Tuesday: trip to the customer by car.
            e(1, 5, 31, .startTrip), e(1, 8, 31, .startWork, "cust-wob"), e(1, 10, 12, .note, nil, .watch, note: "demo-n2"),
            e(1, 12, 15, .pause), e(1, 12, 45, .resume), e(1, 18, 2, .startTravel), e(1, 21, 4, .endTrip),
            // Wednesday: phone forgotten at home, everything from the watch.
            e(2, 7, 58, .startWork, "office", .watch), e(2, 12, 0, .pause, nil, .watch),
            e(2, 12, 45, .resume, nil, .watch), e(2, 17, 12, .stop, nil, .watch),
            // Thursday: office.
            e(3, 8, 2, .enterPlace, "office"), e(3, 11, 2, .note, nil, .watch, note: "demo-n3"),
            e(3, 12, 0, .exitPlace, "office"), e(3, 12, 30, .enterPlace, "office"), e(3, 16, 40, .exitPlace, "office"),
            // Friday: home office via the NFC tag, still running at 14:20.
            e(4, 7, 52, .startHomeOffice), e(4, 12, 0, .pause), e(4, 12, 30, .resume),
        ]
        return all
    }

    public static func notes(calendar: WaybookCalendar) -> [Note] {
        let monday = DayKey(year: 2026, month: 11, day: 16)
        func at(_ d: Int, _ h: Int, _ m: Int) -> Date {
            calendar.date(calendar.adding(days: d, to: monday), hour: h, minute: m)
        }
        return [
            Note(id: "demo-n1", date: at(0, 17, 20), language: "de", device: .watch, duration: 24,
                 text: "Prüfstand-Auswertung, Lieferantentermin vorbereitet", transcriptState: .done),
            Note(id: "demo-n2", date: at(1, 10, 12), language: "de", device: .watch, duration: 18,
                 text: "Vormittags Inbetriebnahme beim Kunden, Messprotokoll abgestimmt", transcriptState: .done),
            Note(id: "demo-n3", date: at(3, 11, 2), language: "en", device: .watch, duration: 31,
                 text: "Design review for the new test bench, then supplier quotes", transcriptState: .done,
                 confirmed: true),
        ]
    }
}
