import XCTest
@testable import WaybookKit

final class VacationTests: XCTestCase {
    private func start(_ time: String, title: String? = nil, id: String) -> JournalEvent {
        JournalEvent(id: id, date: t(time), kind: .vacationStart, device: .phone, value: title)
    }

    func testPairsStartAndEndAndIgnoresStrayEvents() {
        let events = [
            ev("2026-08-01 07:00", .vacationEnd),                 // end without a start
            start("2026-08-01 08:00", title: " Norwegen ", id: "a"),
            start("2026-08-02 09:00", id: "b"),                   // start while one runs
            ev("2026-08-15 18:00", .vacationEnd),
            start("2026-10-03 10:00", id: "c"),
        ]
        let list = Vacations.derive(events, data: VacationData())
        XCTAssertEqual(list.map(\.id), ["va", "vc"])
        XCTAssertEqual(list[0].title, "Norwegen")
        XCTAssertEqual(list[0].end, t("2026-08-15 18:00"))
        XCTAssertNil(list[1].title)
        XCTAssertEqual(list.running?.id, "vc")
        XCTAssertEqual(list.containing(t("2026-08-10 12:00"))?.id, "va")
        XCTAssertNil(list.containing(t("2026-09-01 12:00")))
        XCTAssertEqual(list[0].days(calendar: cal, now: t("2026-11-01 12:00")).count, 15)
    }

    func testEditsChangeTitleAndDatesAndDelete() {
        let events = [start("2026-08-01 08:00", id: "a"), ev("2026-08-15 18:00", .vacationEnd),
                      start("2026-09-01 08:00", id: "b"), ev("2026-09-03 18:00", .vacationEnd)]
        var data = VacationData()
        data.update("va") {
            $0.title = "Lofoten"
            $0.start = t("2026-07-31 15:00")
        }
        data.update("vb") { $0.deleted = true }
        let list = Vacations.derive(events, data: data)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].title, "Lofoten")
        XCTAssertEqual(list[0].start, t("2026-07-31 15:00"))

        // An end before the start is ignored.
        data.update("va") { $0.end = t("2026-07-01 10:00") }
        XCTAssertEqual(Vacations.derive(events, data: data)[0].end, t("2026-08-15 18:00"))
    }

    func testEditDecodesTolerantly() throws {
        let json = #"{"edits":{"va":{"title":"Harz","favoritesOnly":true,"unknown":1}}}"#
        let data = try JSONDecoder().decode(VacationData.self, from: Data(json.utf8))
        XCTAssertEqual(data.edit("va").title, "Harz")
        XCTAssertTrue(data.edit("va").favoritesOnly)
        XCTAssertEqual(data.edit("va").excludedMedia, [])
        XCTAssertFalse(data.edit("va").deleted)
    }

    func testDiaryNotesStayOutOfWork() {
        let list = Vacations.derive([start("2026-08-01 08:00", id: "a"), ev("2026-08-15 18:00", .vacationEnd)],
                                    data: VacationData())
        let work = Note(id: "w", date: t("2026-07-31 10:00"), language: "de", device: .phone, text: "Review", transcriptState: .done)
        let diary = Note(id: "d", date: t("2026-08-03 10:00"), language: "de", device: .watch, text: "Fjord", transcriptState: .done)
        XCTAssertEqual(list.workNotes([work, diary]).map(\.id), ["w"])
        let hotel = Visit(arrival: t("2026-08-03 20:00"), departure: t("2026-08-04 09:00"), lat: 60.39, lon: 5.32)
        let office = Visit(arrival: t("2026-07-31 08:00"), departure: t("2026-07-31 16:00"), lat: 52.37, lon: 9.73)
        XCTAssertEqual(list.outside([hotel, office]), [office])
    }

    func testFolderName() {
        let v = Vacation(id: "v1", title: "Südtirol & Gardasee", start: t("2026-08-01 08:00"), end: nil)
        XCTAssertEqual(v.folderName(calendar: cal), "2026-08-suedtirol-gardasee")
        XCTAssertEqual(Vacation(id: "v2", title: nil, start: t("2026-08-07 08:00"), end: nil).folderName(calendar: cal), "2026-08-7")
        XCTAssertEqual(Vacation.slug("Ålesund, Norway!"), "aalesund-norway")
    }

    func testProjectorFollowsHolidayEventsOfTheWatch() {
        let now = t("2026-08-02 12:00")
        let snapshot = WatchSnapshot(generatedAt: t("2026-08-01 07:00"), dayStart: t("2026-08-01 00:00"),
                                     weekStart: t("2026-07-27 00:00"), current: nil, tripActive: false,
                                     todayCompleted: 0, weekCompleted: 0, lastNoteAt: nil, places: [], knownEventIDs: [])
        let started = StatusProjector.project(snapshot: snapshot, localEvents: [ev("2026-08-01 09:00", .vacationStart, device: .watch)],
                                              calendar: cal, now: now)
        XCTAssertEqual(started.vacationSince, t("2026-08-01 09:00"))
        XCTAssertNil(started.current)
        var running = snapshot
        running.vacationSince = t("2026-07-30 09:00")
        let ended = StatusProjector.project(snapshot: running, localEvents: [ev("2026-08-02 10:00", .vacationEnd, device: .watch)],
                                            calendar: cal, now: now)
        XCTAssertNil(ended.vacationSince)
    }
}

final class DiaryTests: XCTestCase {
    /// A walk from (lat0, lon0) eastwards, one fix a minute, `metres` per minute.
    private func walk(from time: String, minutes: Int, lat: Double, lon: Double, metres: Double) -> [TrackPoint] {
        let start = t(time)
        let k = metres / (111_320 * cos(lat * .pi / 180))
        return (0...minutes).map { i in
            TrackPoint(t: start.addingTimeInterval(Double(i) * 60), lat: lat, lon: lon + Double(i) * k, acc: 10)
        }
    }

    private func stay(from time: String, minutes: Int, lat: Double, lon: Double) -> [TrackPoint] {
        walk(from: time, minutes: minutes, lat: lat, lon: lon, metres: 0)
    }

    func testDaysStopsRouteAndNotes() {
        let v = Vacation(id: "v1", title: "Harz", start: t("2026-08-01 09:00"), end: t("2026-08-02 18:00"))
        let goslar = Place(id: "p1", name: "Ferienwohnung", kind: .private, latitude: 51.906, longitude: 10.43)
        var points = stay(from: "2026-08-01 09:00", minutes: 30, lat: 51.906, lon: 10.43)
        points += walk(from: "2026-08-01 09:31", minutes: 60, lat: 51.906, lon: 10.4302, metres: 80)
        let end = points.last!
        points += stay(from: "2026-08-01 10:32", minutes: 40, lat: end.lat, lon: end.lon)
        points.append(TrackPoint(t: t("2026-08-01 11:30"), lat: 52.5, lon: 13.4, acc: 1500))   // a cell fix, ignored
        let notes = [
            Note(id: "n1", date: t("2026-08-01 10:40"), language: "de", device: .watch, text: "Kaffee am Marktplatz", transcriptState: .done),
            Note(id: "n0", date: t("2026-07-31 10:40"), language: "de", device: .phone, text: "Arbeit", transcriptState: .done),
        ]
        let data = LocationData(points: points)
        let days = DiaryBuilder(places: [goslar], geodata: .none, calendar: cal)
            .days(v, location: { i in LocationData(points: data.points(in: i)) }, notes: notes, now: t("2026-11-01 12:00"))
        XCTAssertEqual(days.map(\.day.description), ["2026-08-01", "2026-08-02"])
        let first = days[0]
        XCTAssertEqual(first.interval.start, t("2026-08-01 09:00"))
        XCTAssertEqual(first.stops.count, 2)
        XCTAssertEqual(first.stops[0].name, "Ferienwohnung")
        XCTAssertNil(first.stops[1].name)
        XCTAssertEqual(first.placeNames, ["Ferienwohnung"])
        XCTAssertEqual(first.notes.map(\.id), ["n1"])
        XCTAssertEqual(first.distance, 4800, accuracy: 150)
        XCTAssertLessThan(first.route.count, points.count)
        XCTAssertFalse(first.route.contains { $0.acc > 100 })
        XCTAssertEqual(MediaMatcher.stop(at: t("2026-08-01 10:40"), in: first), 1)
        XCTAssertNil(MediaMatcher.stop(at: t("2026-08-01 10:00"), in: first))
        XCTAssertTrue(days[1].isEmpty)
    }

    func testStopsOfOneTownMerge() {
        let a = DiaryStop(start: t("2026-08-01 10:00"), end: t("2026-08-01 10:30"), lat: 60.39, lon: 5.32, name: "Bergen")
        let b = DiaryStop(start: t("2026-08-01 10:40"), end: t("2026-08-01 12:30"), lat: 60.395, lon: 5.33, name: "Bergen")
        let c = DiaryStop(start: t("2026-08-01 15:00"), end: t("2026-08-01 18:00"), lat: 60.86, lon: 7.11, name: "Flåm")
        let merged = DiaryBuilder.merged([a, b, c])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].start, a.start)
        XCTAssertEqual(merged[0].end, b.end)
        XCTAssertEqual(merged[0].lat, b.lat)
    }

    func testPolylineKeepsCorners() {
        var pts: [TrackPoint] = []
        for i in 0...50 { pts.append(TrackPoint(t: Date(timeIntervalSince1970: Double(i)), lat: 52, lon: 10 + Double(i) * 0.0001)) }
        for i in 1...50 { pts.append(TrackPoint(t: Date(timeIntervalSince1970: Double(50 + i)), lat: 52 + Double(i) * 0.0001, lon: 10.005)) }
        let s = Polyline.simplify(pts, tolerance: 5)
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s[1].t, pts[50].t)
        XCTAssertEqual(Polyline.simplify(pts, tolerance: 0.001, maxPoints: 10).count <= 10, true)
    }

    func testMediaMatchingByTimeThenPlace() {
        let day = DiaryDay(day: DayKey("2026-08-01")!, interval: DateInterval(start: t("2026-08-01 00:00"), end: t("2026-08-02 00:00")),
                           stops: [DiaryStop(start: t("2026-08-01 10:00"), end: t("2026-08-01 12:00"), lat: 60.39, lon: 5.32, name: "Bergen"),
                                   DiaryStop(start: t("2026-08-01 15:00"), end: t("2026-08-01 18:00"), lat: 60.86, lon: 7.11, name: "Flåm")])
        XCTAssertEqual(MediaMatcher.stop(for: MediaItem(id: "1", date: t("2026-08-01 12:10")), in: day), 0)
        XCTAssertEqual(MediaMatcher.stop(for: MediaItem(id: "2", date: t("2026-08-01 14:50")), in: day), 1)
        XCTAssertNil(MediaMatcher.stop(for: MediaItem(id: "3", date: t("2026-08-01 13:30")), in: day))
        XCTAssertEqual(MediaMatcher.stop(for: MediaItem(id: "4", date: t("2026-08-01 13:30"), lat: 60.861, lon: 7.112), in: day), 1)

        let items = [MediaItem(id: "a", date: t("2026-08-01 11:00")), MediaItem(id: "b", date: t("2026-08-03 11:00")),
                     MediaItem(id: "c", date: t("2026-08-01 09:00"), favorite: true)]
        XCTAssertEqual(MediaMatcher.byDay(items, days: [day])[day.day]?.map(\.id), ["c", "a"])
        var options = VacationEdit()
        options.excludedMedia = ["a"]
        XCTAssertEqual(MediaMatcher.selected(items, options: options).map(\.id), ["b", "c"])
        options.favoritesOnly = true
        XCTAssertEqual(MediaMatcher.selected(items, options: options).map(\.id), ["c"])
    }

    func testPresentationDataInTimeOrder() throws {
        let stops = [DiaryStop(start: t("2026-08-01 10:00"), end: t("2026-08-01 12:00"), lat: 60.39, lon: 5.32, name: "Bergen"),
                     DiaryStop(start: t("2026-08-01 15:00"), end: t("2026-08-01 18:00"), lat: 60.86, lon: 7.11, name: "Flåm")]
        let route = [TrackPoint(t: t("2026-08-01 10:00"), lat: 60.39, lon: 5.32), TrackPoint(t: t("2026-08-01 13:00"), lat: 60.6, lon: 6.2),
                     TrackPoint(t: t("2026-08-01 15:00"), lat: 60.86, lon: 7.11)]
        let note = Note(id: "n", date: t("2026-08-01 16:00"), language: "de", device: .watch, text: "Die Bahn ist steil", transcriptState: .done)
        let empty = Note(id: "e", date: t("2026-08-01 16:30"), language: "de", device: .watch, transcriptState: .failed)
        let day = DiaryDay(day: DayKey("2026-08-01")!, interval: DateInterval(start: t("2026-08-01 00:00"), end: t("2026-08-02 00:00")),
                           route: route, stops: stops, distances: [.train: 20_000, .walk: 3_000], notes: [note, empty], distance: 95_000)
        let quiet = DiaryDay(day: DayKey("2026-08-02")!, interval: DateInterval(start: t("2026-08-02 00:00"), end: t("2026-08-03 00:00")))
        let media = [PresentationMedia(item: MediaItem(id: "p", date: t("2026-08-01 11:00")), file: "media/p.jpg", width: 2048, height: 1536),
                     PresentationMedia(item: MediaItem(id: "v", date: t("2026-08-01 13:30"), isVideo: true), file: "media/v.mp4",
                                       poster: "media/v.jpg", width: 1920, height: 1080, duration: 12.345)]
        // A plain projection standing in for the map snapshot.
        let map = RenderedMap(file: "maps/2026-08-01.jpg", width: 1000, height: 600) { lat, lon in
            ((lon - 5) * 400, (61 - lat) * 600)
        }
        let text = PresentationText(dayTitle: { "Day \($0.day)" }, time: { _ in "hh:mm" },
                                    distance: { "\(Int($0 / 1000)) km" }, mode: { $0.rawValue })
        let days = PresentationBuilder.days([day, quiet], media: media, maps: [day.day: map], text: text)
        XCTAssertEqual(days.count, 1)
        let d = days[0]
        XCTAssertEqual(d.places, "Bergen → Flåm")
        XCTAssertEqual(d.summary, "95 km · train 20 km · walk 3 km")
        XCTAssertEqual(d.entries.map(\.kind), [.photo, .video, .text])
        XCTAssertEqual(d.entries.map(\.stop), [0, nil, 1])
        XCTAssertEqual(d.entries[1].duration, 12.3)
        XCTAssertEqual(d.map?.route.count, 3)
        XCTAssertEqual(d.map?.stops.map(\.at), [0, 2])
        XCTAssertEqual(d.map!.stops[1].x, 844, accuracy: 0.1)

        let overview = PresentationBuilder.overview([day], rendered: map)
        XCTAssertEqual(overview.stops.compactMap(\.name), ["Bergen", "Flåm"])

        var data = PresentationData(title: "Norwegen", subtitle: "August 2026", lang: "de", days: days)
        data.overview = overview
        let script = try data.script()
        XCTAssertTrue(script.hasPrefix("window.WAYBOOK = {"))
        XCTAssertTrue(script.contains("\"file\":\"media/p.jpg\""))
    }

    func testDemoHoliday() {
        let events = DemoData.events(calendar: cal)
        let list = Vacations.derive(events, data: VacationData())
        XCTAssertEqual(list.map(\.title), ["Harz"])
        let data = DemoData.location(calendar: cal)
        let days = DiaryBuilder(places: DemoData.places, geodata: .none, calendar: cal)
            .days(list[0], location: { i in LocationData(points: data.points(in: i), visits: data.visits) },
                  notes: DemoData.notes(calendar: cal), now: DemoData.now(calendar: cal))
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days[0].notes.count, 2)
        XCTAssertGreaterThanOrEqual(days[0].stops.count, 3)
        XCTAssertGreaterThan(days[0].distance, 80_000)
        XCTAssertEqual(days[1].stops.last?.name, "Home")
        // The holiday's notes stay out of the work log.
        XCTAssertFalse(list.workNotes(DemoData.notes(calendar: cal)).contains { $0.id.hasPrefix("demo-h") })
    }

    func testRegionHasAMinimumSize() {
        let r = PresentationBuilder.region([(60.39, 5.32)])!
        XCTAssertEqual(r.latSpan * 110_540, 2000, accuracy: 1)
        let wide = PresentationBuilder.region([(60.39, 5.32), (60.86, 7.11)])!
        XCTAssertEqual(wide.lonSpan, (7.11 - 5.32) * 1.3, accuracy: 0.0001)
    }
}
