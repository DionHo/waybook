import XCTest
@testable import WaybookKit

/// Points from `a` to `b` at `speed` m/s, one fix every `every` seconds.
func drive(from a: (Double, Double), to b: (Double, Double), start: Date, speed: Double, every: Double = 10,
           stopsEvery: Double? = nil, stopFor: Double = 60) -> [TrackPoint] {
    let dist = Geo.distance(a.0, a.1, b.0, b.1)
    var pts: [TrackPoint] = []
    var t = start
    var covered = 0.0
    var sinceStop = 0.0
    while covered < dist {
        let f = covered / dist
        pts.append(TrackPoint(t: t, lat: a.0 + (b.0 - a.0) * f, lon: a.1 + (b.1 - a.1) * f, acc: 10, speed: speed))
        if let every2 = stopsEvery, sinceStop >= every2 {
            // Standing still for a while (traffic light, station).
            var s = 0.0
            while s < stopFor {
                t = t.addingTimeInterval(every)
                s += every
                pts.append(TrackPoint(t: t, lat: a.0 + (b.0 - a.0) * f, lon: a.1 + (b.1 - a.1) * f, acc: 10, speed: 0))
            }
            sinceStop = 0
        }
        t = t.addingTimeInterval(every)
        covered += speed * every
        sinceStop += speed * every
    }
    pts.append(TrackPoint(t: t, lat: b.0, lon: b.1, acc: 10, speed: speed))
    return pts
}

func stay(at p: (Double, Double), from start: Date, minutes: Double, every: Double = 60) -> [TrackPoint] {
    stride(from: 0.0, through: minutes * 60, by: every).map {
        TrackPoint(t: start.addingTimeInterval($0), lat: p.0 + 0.0001 * sin($0), lon: p.1, acc: 15, speed: 0)
    }
}

let hannover = (52.3759, 9.7320)
let wolfsburg = (52.4231, 10.7865)
/// A straight "railway" south of the road between the two cities, 2 km away.
let railA = (52.3580, 9.7400)
let railB = (52.4050, 10.7800)

func testGeodata(stationsOnRail: Bool = true) -> Geodata {
    let rail = RailIndex(lines: [[railA, railB]])
    let mid = (railA.0 + (railB.0 - railA.0) * 0.5, railA.1 + (railB.1 - railA.1) * 0.5)
    let stations = GeoPoints(places: [
        GeoPlace(lat: railA.0, lon: railA.1, country: "DE", name: "Hannover Hbf"),
        GeoPlace(lat: mid.0, lon: mid.1, country: "DE", name: "Lehrte"),
        GeoPlace(lat: railB.0, lon: railB.1, country: "DE", name: "Wolfsburg Hbf"),
    ])
    let airports = GeoPoints(places: [
        GeoPlace(lat: 52.4611, lon: 9.6851, country: "DE", name: "HAJ Hannover"),
        GeoPlace(lat: 48.3538, lon: 11.7861, country: "DE", name: "MUC Munich"),
    ])
    let towns = GeoPoints(places: [GeoPlace(lat: 52.3200, lon: 10.2300, country: "DE", name: "Peine")])
    return Geodata(rail: rail, stations: stations, airports: airports, towns: towns)
}

final class GeodataTests: XCTestCase {
    func testRailIndexBinaryRoundTrip() {
        let index = RailIndex(lines: [[railA, railB]])
        // Encode exactly like tools/build_geodata.py.
        var data = Data("WBRG".utf8)
        data.append(1)
        withUnsafeBytes(of: index.latStep.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: index.lonStep.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        let keys = sampleKeys()
        withUnsafeBytes(of: UInt32(keys.count).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(0)) { data.append(contentsOf: $0) }
        var prev: UInt64 = 0
        for k in keys {
            var v = k - prev
            prev = k
            repeat {
                var b = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { b |= 0x80 }
                data.append(b)
            } while v != 0
        }
        let decoded = RailIndex(data: data)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.count, keys.count)
        XCTAssertTrue(decoded!.isNear(lat: railA.0, lon: railA.1))
    }

    func sampleKeys() -> [UInt64] {
        [RailIndex.key(railA.0, railA.1, 0.0005, 0.00075), RailIndex.key(railB.0, railB.1, 0.0005, 0.00075)].sorted()
    }

    func testRailProximity() {
        let rail = RailIndex(lines: [[railA, railB]])
        let mid = (railA.0 + (railB.0 - railA.0) * 0.3, railA.1 + (railB.1 - railA.1) * 0.3)
        XCTAssertTrue(rail.isNear(lat: mid.0, lon: mid.1))
        XCTAssertTrue(rail.isNear(lat: mid.0 + 0.0004, lon: mid.1), "~45 m off still counts")
        XCTAssertFalse(rail.isNear(lat: mid.0 + 0.003, lon: mid.1), "~330 m off doesn't")
    }

    func testPointsBinaryAndNearest() {
        var data = Data("WBPT".utf8)
        data.append(1)
        let places = [(52.32, 10.23, "DE", "Peine"), (52.37, 9.73, "DE", "Hannover")]
        withUnsafeBytes(of: UInt32(places.count).littleEndian) { data.append(contentsOf: $0) }
        for p in places.sorted(by: { $0.0 < $1.0 }) {
            withUnsafeBytes(of: Int32(p.0 * 1e6).littleEndian) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: Int32(p.1 * 1e6).littleEndian) { data.append(contentsOf: $0) }
            data.append(contentsOf: Array(p.2.utf8))
            let name = Array(p.3.utf8)
            data.append(UInt8(name.count))
            data.append(contentsOf: name)
        }
        let points = GeoPoints(data: data)
        XCTAssertEqual(points?.count, 2)
        XCTAssertEqual(points?.nearest(lat: 52.33, lon: 10.20, within: 15_000)?.0.name, "Peine")
        XCTAssertNil(points?.nearest(lat: 50.0, lon: 8.0, within: 15_000))
    }
}

final class TransportTests: XCTestCase {
    let t0 = t("2026-11-17 05:31")

    func classify(_ pts: [TrackPoint], motion: [MotionSample] = [], geodata: Geodata = testGeodata()) -> TransportMode {
        let f = TransportClassifier.features(points: pts, motion: motion, geodata: geodata,
                                             start: pts.first!.t, end: pts.last!.t)
        return TransportClassifier.classify(f)
    }

    func testCarOnTheRoad() {
        let pts = drive(from: hannover, to: wolfsburg, start: t0, speed: 28, stopsEvery: 15_000, stopFor: 60)
        XCTAssertEqual(classify(pts), .car)
    }

    func testTrainOnTheTracks() {
        let pts = drive(from: railA, to: railB, start: t0, speed: 40, stopsEvery: 35_000, stopFor: 120)
        XCTAssertEqual(classify(pts), .train)
    }

    func testFastTrainWithoutStops() {
        let pts = drive(from: railA, to: railB, start: t0, speed: 55)
        XCTAssertEqual(classify(pts), .train)
    }

    func testWalking() {
        let pts = drive(from: hannover, to: (52.3800, 9.7400), start: t0, speed: 1.4)
        XCTAssertEqual(classify(pts), .walk)
    }

    func testCycling() {
        let pts = drive(from: hannover, to: (52.4100, 9.8000), start: t0, speed: 5)
        XCTAssertEqual(classify(pts), .bike)
    }

    func testFlightGoesDark() {
        let pts = [
            TrackPoint(t: t0, lat: 52.4611, lon: 9.6851, acc: 10, speed: 0),
            TrackPoint(t: t0.addingTimeInterval(60 * 60), lat: 48.3538, lon: 11.7861, acc: 10, speed: 5),
        ]
        XCTAssertEqual(classify(pts), .plane)
    }

    func testMotionDecidesWhenGPSIsAmbiguous() {
        // Slow, stop-and-go: GPS alone would say bike; Core Motion says automotive.
        let pts = drive(from: hannover, to: (52.4100, 9.8000), start: t0, speed: 5)
        let motion = [MotionSample(start: pts.first!.t, end: pts.last!.t, kind: .automotive, confidence: 2)]
        XCTAssertEqual(classify(pts, motion: motion), .car)
    }

    func testNoDataSaysOther() {
        let f = TransportClassifier.features(points: [], motion: [], geodata: .none, start: t0, end: t0.addingTimeInterval(3600))
        XCTAssertEqual(TransportClassifier.classify(f), .other)
    }
}

final class TripDetectionTests: XCTestCase {
    let geodata = testGeodata()

    /// Home → car → customer (4 h) → car → home.
    func tripDay() -> LocationData {
        var pts = drive(from: hannover, to: wolfsburg, start: t("2026-11-17 05:31"), speed: 25)
        let arrive = pts.last!.t
        pts += stay(at: wolfsburg, from: arrive.addingTimeInterval(60), minutes: 9 * 60)
        let leave = pts.last!.t.addingTimeInterval(60)
        pts += drive(from: wolfsburg, to: hannover, start: leave, speed: 25)
        return LocationData(points: pts)
    }

    func testAnalyzerSplitsTheDay() {
        let data = tripDay()
        let interval = DateInterval(start: data.points.first!.t, end: data.points.last!.t)
        let legs = TripAnalyzer(places: allPlaces, geodata: geodata).legs(location: data, interval: interval)
        XCTAssertEqual(legs.count, 3)
        XCTAssertEqual(legs[0].kind, .travel(.car, distance: legs[0].travelDistance))
        if case .stay(_, _, let placeID) = legs[1].kind {
            XCTAssertEqual(placeID, "cust-wob")
        } else {
            XCTFail("expected a stay")
        }
        XCTAssertTrue(legs[2].isTravel)
    }

    func testBuilderFillsDetectedTripWithLegs() {
        let data = tripDay()
        let start = data.points.first!.t, end = data.points.last!.t
        let events = [
            JournalEvent(id: "d1", date: start, kind: .tripDetectedStart, device: .phone),
            JournalEvent(id: "d2", date: end, kind: .tripDetectedEnd, device: .phone),
            // Answer for the outbound car leg.
            JournalEvent(id: "a1", date: end, kind: .driverAnswer, device: .phone,
                         refDate: start.addingTimeInterval(1800), value: "driver"),
        ]
        let builder = TimelineBuilder(places: allPlaces, calendar: cal, geodata: geodata)
        let cache = LegCache()
        let d = builder.build(events, now: end.addingTimeInterval(3600), location: { _ in data }, cache: cache)
        XCTAssertEqual(d.trips.count, 1)
        XCTAssertEqual(d.trips[0].state, .detected)
        XCTAssertEqual(d.segments.map(\.kind), [.travel, .work, .travel])
        XCTAssertEqual(d.segments[0].transport, .car)
        XCTAssertEqual(d.segments[0].drove, true)
        XCTAssertNil(d.segments[2].drove, "return leg not answered yet")
        XCTAssertEqual(d.segments[1].placeID, "cust-wob")
        XCTAssertTrue(d.segments.allSatisfy { $0.state == .detected && $0.source == .track })

        // Same result from the cache.
        let again = builder.build(events, now: end.addingTimeInterval(7200), location: { _ in data }, cache: cache)
        XCTAssertEqual(again.segments, d.segments)
    }

    func testManualEntriesWinOverTheTrack() {
        let data = tripDay()
        let start = data.points.first!.t, end = data.points.last!.t
        let events = [
            JournalEvent(id: "d1", date: start, kind: .tripDetectedStart, device: .phone),
            JournalEvent(id: "m1", date: t("2026-11-17 09:00"), kind: .startWork, device: .watch, placeID: "cust-wob"),
            JournalEvent(id: "m2", date: t("2026-11-17 12:00"), kind: .stop, device: .watch),
            JournalEvent(id: "d2", date: end, kind: .tripDetectedEnd, device: .phone),
        ]
        let d = TimelineBuilder(places: allPlaces, calendar: cal, geodata: geodata)
            .build(events, now: end, location: { _ in data })
        let manual = d.segments.first { $0.id == "sm1" }!
        XCTAssertEqual(manual.source, .watch)
        let overlapping = d.segments.filter { $0.id != "sm1" && $0.start < manual.end! && $0.end! > manual.start }
        XCTAssertTrue(overlapping.isEmpty, "track segments are cut around the manual entry")
    }

    func testManualTripWithoutTrackStaysAsItWas() {
        let events = [ev("2026-11-17 05:31", .startTrip, id: "a"), ev("2026-11-17 21:04", .endTrip, id: "b")]
        let d = TimelineBuilder(places: allPlaces, calendar: cal, geodata: geodata)
            .build(events, now: t("2026-11-17 22:00"), location: { _ in .empty })
        XCTAssertEqual(d.segments.count, 1)
        XCTAssertEqual(d.segments[0].kind, .travel)
    }

    func testHomeOfficeEndsAtTwentyTwoHundredTheSameEvening() {
        let events = [ev("2026-11-20 07:52", .startHomeOffice)]
        let d = build(events, now: "2026-11-20 22:30")
        XCTAssertEqual(d.segments[0].end, t("2026-11-20 22:00"))
        XCTAssertEqual(d.segments[0].state, .detected)
        let office = build([ev("2026-11-20 07:52", .startWork, place: "office")], now: "2026-11-20 22:30")
        XCTAssertNil(office.segments[0].end, "office work isn't cut the same evening")
    }
}

final class SpotAndPlannerTests: XCTestCase {
    let geodata = testGeodata()
    let peine = (52.3205, 10.2310)

    func testRepeatedStaysBecomeASpot() {
        var visits: [Visit] = []
        for day in ["2026-11-03", "2026-11-10", "2026-11-17"] {
            visits.append(Visit(arrival: t("\(day) 09:00"), departure: t("\(day) 11:00"), lat: peine.0, lon: peine.1))
        }
        visits.append(Visit(arrival: t("2026-11-18 08:00"), departure: t("2026-11-18 16:00"),
                            lat: office.latitude, lon: office.longitude))
        visits.append(Visit(arrival: t("2026-11-18 17:00"), departure: t("2026-11-18 17:05"), lat: 52.0, lon: 9.0))
        let spots = SpotFinder.spots(visits: visits, places: allPlaces, dismissed: [], geodata: geodata,
                                     now: t("2026-11-28 12:00"))
        XCTAssertEqual(spots.count, 1)
        XCTAssertEqual(spots[0].visits, 3)
        XCTAssertEqual(spots[0].town, "Peine")
        XCTAssertEqual(minutes(spots[0].total), 6 * 60)

        let dismissed = [DismissedSpot(lat: peine.0, lon: peine.1, until: nil)]
        XCTAssertTrue(SpotFinder.spots(visits: visits, places: allPlaces, dismissed: dismissed, geodata: geodata,
                                       now: t("2026-11-28 12:00")).isEmpty)
        let later = [DismissedSpot(lat: peine.0, lon: peine.1, until: t("2026-11-27 00:00"))]
        XCTAssertEqual(SpotFinder.spots(visits: visits, places: allPlaces, dismissed: later, geodata: geodata,
                                        now: t("2026-11-28 12:00")).count, 1, "Ask later has expired")
    }

    func testMorningQuestion() {
        let workday: (DayKey) -> Bool = { !cal.isWeekend($0) }
        let empty = Timeline(segments: [], trips: [])
        // Friday 07:00 at home: today 08:30.
        XCTAssertEqual(HomeOfficePlanner.morningQuestion(now: t("2026-11-20 07:00"), atHome: true, timeline: empty,
                                                         calendar: cal, hour: 8, minute: 30, isWorkday: workday),
                       t("2026-11-20 08:30"))
        // Friday evening: next is Monday.
        XCTAssertEqual(HomeOfficePlanner.morningQuestion(now: t("2026-11-20 19:00"), atHome: true, timeline: empty,
                                                         calendar: cal, hour: 8, minute: 30, isWorkday: workday),
                       t("2026-11-23 08:30"))
        XCTAssertNil(HomeOfficePlanner.morningQuestion(now: t("2026-11-20 07:00"), atHome: false, timeline: empty,
                                                       calendar: cal, hour: 8, minute: 30, isWorkday: workday))
        // Already working this morning: tomorrow (Saturday) is no workday → Monday.
        let tl = Timeline(derived: build([ev("2026-11-20 07:52", .startHomeOffice)], now: "2026-11-20 08:00"),
                          overrides: Overrides())
        XCTAssertEqual(HomeOfficePlanner.morningQuestion(now: t("2026-11-20 08:00"), atHome: true, timeline: tl,
                                                         calendar: cal, hour: 8, minute: 30, isWorkday: workday),
                       t("2026-11-23 08:30"))
    }

    func testAtHomeAndEveningReminder() {
        XCTAssertFalse(HomeOfficePlanner.isAtHome(events: []))
        XCTAssertTrue(HomeOfficePlanner.isAtHome(events: [ev("2026-11-20 06:00", .enterPlace, place: "home")]))
        XCTAssertFalse(HomeOfficePlanner.isAtHome(events: [ev("2026-11-20 06:00", .enterPlace, place: "home"),
                                                           ev("2026-11-20 07:30", .exitPlace, place: "home")]))
        let ho = Segment(id: "s", start: t("2026-11-20 07:52"), end: nil, kind: .work, placeID: Place.homeID,
                         state: .confirmed, source: .phone)
        XCTAssertEqual(HomeOfficePlanner.eveningReminder(running: ho, now: t("2026-11-20 15:00"), calendar: cal),
                       t("2026-11-20 20:00"))
        XCTAssertNil(HomeOfficePlanner.eveningReminder(running: ho, now: t("2026-11-20 20:30"), calendar: cal))
    }
}

final class LocationStoreTests: XCTestCase {
    func testTracksVisitsMotionAndAudio() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("waybook-loc-" + WaybookID.make())
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(directory: dir)
        // Across midnight UTC.
        let pts = drive(from: hannover, to: wolfsburg, start: t("2026-11-17 00:30"), speed: 25, every: 60)
        try store.appendTrack(Array(pts.prefix(20)))
        try store.appendTrack(Array(pts.dropFirst(20)))
        let back = store.track(from: pts.first!.t, to: pts.last!.t)
        XCTAssertEqual(back.count, pts.count)

        try store.appendVisit(Visit(arrival: t("2026-11-17 08:00"), departure: nil, lat: 1, lon: 2))
        try store.appendVisit(Visit(arrival: t("2026-11-17 08:00"), departure: t("2026-11-17 12:00"), lat: 1, lon: 2))
        XCTAssertEqual(store.visits.count, 1)
        XCTAssertEqual(store.visits[0].departure, t("2026-11-17 12:00"))

        try store.appendMotion([MotionSample(start: t("2026-11-17 05:00"), end: t("2026-11-17 06:00"), kind: .automotive, confidence: 2)])
        XCTAssertEqual(store.motion(from: t("2026-11-17 05:30"), to: t("2026-11-17 05:40")).count, 1)

        try store.upsert(note: Note(id: "old", date: t("2026-10-01 10:00"), language: "de", device: .watch,
                                    audioFile: "old.m4a", text: "x", transcriptState: .done, confirmed: true))
        try store.upsert(note: Note(id: "new", date: t("2026-11-27 10:00"), language: "de", device: .watch,
                                    audioFile: "new.m4a", text: "y", transcriptState: .done, confirmed: true))
        XCTAssertEqual(try store.pruneAudio(confirmedBefore: t("2026-10-28 00:00")), 1)
        XCTAssertNil(store.notes.first { $0.id == "old" }?.audioFile)
        XCTAssertEqual(store.notes.first { $0.id == "new" }?.audioFile, "new.m4a")

        let reopened = try Store(directory: dir)
        XCTAssertEqual(reopened.track(from: pts.first!.t, to: pts.last!.t).count, pts.count)
        XCTAssertEqual(reopened.visits.count, 1)
    }

    /// The watch's first track transfer asks from `.distantPast`: that must neither walk every
    /// day since year 1 (half a minute on the watch, which killed the app) nor miss points.
    func testOpenEndedTrackQueryIsQuick() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("waybook-open-" + WaybookID.make())
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(directory: dir)
        XCTAssertTrue(store.track(from: .distantPast, to: t("2026-11-30 12:00")).isEmpty)
        let early = drive(from: hannover, to: wolfsburg, start: t("2026-01-05 08:00"), speed: 25, every: 60)
        let late = drive(from: wolfsburg, to: hannover, start: t("2026-11-17 23:50"), speed: 25, every: 60)
        try store.appendTrack(early + late)
        try store.appendMotion([MotionSample(start: t("2026-11-17 05:00"), end: t("2026-11-17 06:00"), kind: .automotive, confidence: 2)])

        let started = Date()
        let all = store.track(from: Date.distantPast.addingTimeInterval(1), to: t("2026-11-30 12:00"))
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        XCTAssertEqual(all.count, early.count + late.count)
        XCTAssertEqual(store.track(from: t("2026-06-01 00:00"), to: .distantFuture).count, late.count)
        XCTAssertEqual(store.track(from: t("2026-06-01 00:00"), to: t("2026-11-01 00:00")).count, 0)
        XCTAssertEqual(store.motion(from: .distantPast, to: .distantFuture).count, 1)
    }
}

extension Leg {
    var travelDistance: Double {
        if case .travel(_, let d) = kind { return d }
        return 0
    }
}

final class DemoDataTests: XCTestCase {
    func testDemoTripLooksAsIntended() {
        let location = DemoData.location(calendar: cal)
        let d = TimelineBuilder(places: DemoData.places, calendar: cal)
            .build(DemoData.events(calendar: cal), now: DemoData.now(calendar: cal), location: { _ in location })
        let tuesday = cal.dayInterval(DayKey("2026-11-17")!)
        let segs = d.segments.filter { $0.start >= tuesday.start && $0.start < tuesday.end }
        XCTAssertEqual(segs.map(\.kind), [.travel, .work, .travel])
        XCTAssertEqual(segs.map(\.transport), [.car, nil, .car])
        XCTAssertEqual(segs[0].drove, true)
        XCTAssertNil(segs[2].drove)
        XCTAssertEqual(segs[1].placeID, "cust-wob")
        // The Harz hotel is no place worth naming: holiday visits are left out.
        let vacations = Vacations.derive(DemoData.events(calendar: cal), data: VacationData())
        let spots = SpotFinder.spots(visits: vacations.outside(location.visits), places: DemoData.places, dismissed: [],
                                     geodata: .none, now: DemoData.now(calendar: cal))
        XCTAssertEqual(spots.count, 1)
    }
}

final class TripDetectorTests: XCTestCase {
    func testTripFoundInALateWatchTrack() {
        var pts = stay(at: (home.latitude, home.longitude), from: t("2026-11-18 06:00"), minutes: 60, every: 600)
        pts += drive(from: (home.latitude, home.longitude), to: wolfsburg, start: t("2026-11-18 07:05"), speed: 25, every: 300)
        pts += stay(at: wolfsburg, from: t("2026-11-18 09:00"), minutes: 300, every: 900)
        pts += drive(from: wolfsburg, to: (home.latitude, home.longitude), start: t("2026-11-18 14:10"), speed: 25, every: 300)
        pts += stay(at: (home.latitude, home.longitude), from: t("2026-11-18 16:00"), minutes: 60, every: 600)
        let trips = TripDetector.trips(in: pts, anchors: [home, office], minDistance: 20_000)
        XCTAssertEqual(trips.count, 1)
        XCTAssertLessThanOrEqual(trips[0].start, t("2026-11-18 07:30"))
        XCTAssertGreaterThanOrEqual(trips[0].end, t("2026-11-18 14:30"))
        XCTAssertTrue(TripDetector.trips(in: stay(at: (home.latitude, home.longitude), from: t("2026-11-18 06:00"), minutes: 60),
                                         anchors: [home], minDistance: 20_000).isEmpty)
    }
}

/// Checks the real offline data built by tools/build_geodata.py (skipped if it isn't there).
final class RealGeodataTests: XCTestCase {
    func testBundledGeodata() throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("WaybookPhone/Resources/Geodata")
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("rail.bin").path) else {
            throw XCTSkip("no geodata")
        }
        let g = Geodata.load(from: dir)
        let rail = try XCTUnwrap(g.rail)
        XCTAssertGreaterThan(rail.count, 100_000)
        // Hannover Hbf platforms, and the Hannover–Berlin line near Lehrte.
        XCTAssertTrue(rail.isNear(lat: 52.3768, lon: 9.7413))
        XCTAssertTrue(rail.isNear(lat: 52.3765, lon: 9.9742))
        // A2 motorway near Garbsen and a field near Wunstorf: not along a railway.
        XCTAssertFalse(rail.isNear(lat: 52.4319, lon: 9.5933))
        XCTAssertFalse(rail.isNear(lat: 52.4700, lon: 9.4200))
        XCTAssertEqual(g.stations?.nearest(lat: 52.3768, lon: 9.7413, within: 500)?.0.name.contains("Hannover"), true)
        XCTAssertEqual(g.airports?.nearest(lat: 52.4611, lon: 9.6851, within: 3000)?.0.name.hasPrefix("HAJ"), true)
        XCTAssertEqual(g.townName(lat: 52.3205, lon: 10.2310), "Peine")
    }
}
