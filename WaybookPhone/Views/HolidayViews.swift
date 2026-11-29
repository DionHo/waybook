import MapKit
import Photos
import SwiftUI
import WaybookKit
import WebKit

/// Today, while a holiday runs: where you are in it, and the diary at hand.
struct HolidayCard: View {
    @EnvironmentObject private var model: AppModel
    let vacation: Vacation
    @State private var writing = false
    @State private var confirmEnd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "sun.horizon.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading) {
                    Text(model.title(of: vacation))
                        .font(.headline)
                    Text("On holiday \(model.dates(of: vacation)) · day \(Int(dayNumber))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Dictate", systemImage: "mic.fill") { model.showDictation = true }
                Button("Write", systemImage: "square.and.pencil") { writing = true }
                Button("End", systemImage: "flag.checkered") { confirmEnd = true }
            }
            .buttonStyle(.bordered)
            NavigationLink {
                HolidayView(vacationID: vacation.id)
            } label: {
                Label("Diary and presentation", systemImage: "book.pages")
            }
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $writing) {
            NavigationStack { DiaryEntrySheet(range: vacation.interval(now: model.now)) }
        }
        .confirmationDialog("End the holiday now?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End holiday") { model.endVacation() }
        } message: {
            Text("Holiday mode stops: the detailed track ends and trip detection starts again.")
        }
    }

    private var dayNumber: Int {
        vacation.days(calendar: model.calendar, now: model.now).count
    }
}

/// Today, otherwise: one tap into holiday mode.
struct HolidayStartSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var asking = false
    @State private var title = ""

    var body: some View {
        Section {
            Button("Start holiday", systemImage: "sun.horizon") { asking = true }
            NavigationLink {
                HolidaysView()
            } label: {
                Label("Holidays", systemImage: "book.pages")
            }
        } footer: {
            Text("Holiday mode records the route in detail, keeps business trips out and collects your notes as a diary.")
        }
        .alert("Start holiday", isPresented: $asking) {
            TextField("Where to? (optional)", text: $title)
            Button("Start") {
                model.startVacation(title: title)
                title = ""
            }
            Button("Cancel", role: .cancel) { title = "" }
        } message: {
            Text("You can rename it later.")
        }
    }
}

/// Every holiday; start one or add one that is over.
struct HolidaysView: View {
    @EnvironmentObject private var model: AppModel
    @State private var adding = false
    @State private var asking = false
    @State private var title = ""
    @State private var away: [AwayPeriod] = []

    var body: some View {
        List {
            if model.runningVacation == nil {
                Section {
                    Button("Start holiday now", systemImage: "sun.horizon") { asking = true }
                    Button("Add a past holiday", systemImage: "calendar.badge.plus") { adding = true }
                }
            }
            if !away.isEmpty {
                Section {
                    ForEach(away) { period in
                        awayRow(period)
                    }
                } header: {
                    Text("Trips away")
                } footer: {
                    Text("Days off far from home. Make one a holiday to get its diary and a presentation; swipe to hide it.")
                }
            }
            Section {
                if model.vacations.isEmpty {
                    Text("No holidays yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.vacations.reversed()) { v in
                    NavigationLink {
                        HolidayView(vacationID: v.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(model.title(of: v))
                                    .font(.headline)
                                if v.isRunning {
                                    Text("now")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .background(.orange.opacity(0.2), in: Capsule())
                                }
                            }
                            Text(model.dates(of: v))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                NavigationLink {
                    NASPhotosSettingsView()
                } label: {
                    Label("Photos on the NAS", systemImage: "externaldrive")
                }
            } footer: {
                Text("For presentations, besides the Photos library: e.g. a camera's pictures in a NAS folder. You choose the folders on each holiday's screen.")
            }
            Section {
                Stepper(value: $model.settings.awayRadiusKm, in: 10...150, step: 5) {
                    LabeledContent("Away from", value: "\(Int(model.settings.awayRadiusKm)) km")
                }
                .onChange(of: model.settings.awayRadiusKm) { _, _ in model.updateVacationTracking() }
                Toggle("Precise track", isOn: $model.settings.vacationPreciseTrack)
                    .onChange(of: model.settings.vacationPreciseTrack) { _, _ in model.updateVacationTracking() }
                NavigationLink {
                    TimeOffView()
                } label: {
                    Label("Time off", systemImage: "calendar")
                }
            } header: {
                Text("Recording")
            } footer: {
                Text("During a holiday and on days off (weekends, public holidays, time off), Waybook records your route only while you are farther from home than this. Precise: GPS to about 10 m, for walks and hikes. Off: about 100 m, which lasts much longer on battery. The track stays on this iPhone.")
            }
        }
        .navigationTitle("Holidays")
        .task(id: "\(model.vacations.count)|\(model.settings.awayRadiusKm)|\(model.timeline.trips.count)") {
            away = await model.awaySuggestions()
        }
        .sheet(isPresented: $adding) {
            NavigationStack { AddHolidaySheet() }
        }
        .alert("Start holiday", isPresented: $asking) {
            TextField("Where to? (optional)", text: $title)
            Button("Start") {
                model.startVacation(title: title)
                title = ""
            }
            Button("Cancel", role: .cancel) { title = "" }
        }
    }

    private func awayRow(_ period: AwayPeriod) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.placeName(of: period) ?? String(localized: "Trip away"))
                    .font(.headline)
                Text(verbatim: awayDates(period))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Make holiday") {
                model.makeHoliday(from: period)
                away.removeAll { $0.id == period.id }
            }
            .buttonStyle(.bordered)
        }
        .swipeActions {
            Button("Hide", role: .destructive) {
                model.dismissAway(period)
                away.removeAll { $0.id == period.id }
            }
        }
    }

    private func awayDates(_ period: AwayPeriod) -> String {
        guard let end = period.end else {
            return String(localized: "since \(period.start.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute()))")
        }
        return (period.start..<max(end, period.start.addingTimeInterval(60))).formatted(.interval.day().month(.wide).hour().minute())
    }
}

/// A holiday that is over, entered afterwards; its diary comes from what was recorded then.
struct AddHolidaySheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var first: DayKey?
    @State private var last: DayKey?

    var body: some View {
        Form {
            TextField("Title, e.g. Norway", text: $title)
            Section {
                DayRangeCalendar(calendar: model.calendar, today: model.today, first: $first, last: $last, latest: model.today)
            } footer: {
                Text("Tap the first day, then the last.")
            }
            if let first {
                Text(verbatim: TimeOffFormat.dates(first: first, last: last ?? first, calendar: model.calendar))
            }
        }
        .navigationTitle("Past holiday")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    guard let first else { return }
                    let cal = model.calendar
                    let start = cal.startOfDay(first)
                    let end = min(model.now, cal.dayInterval(last ?? first).end)
                    if model.addVacation(title: title, start: start, end: end) {
                        dismiss()
                    } else {
                        model.message = String(localized: "These days overlap another holiday.")
                    }
                }
                .disabled(first == nil)
            }
        }
    }
}

/// One holiday: its days, the absences, and the presentation.
struct HolidayView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var presentations: PresentationService
    let vacationID: String
    @State private var days: [DiaryDay] = []
    @State private var media: [LibraryMedia] = []
    @State private var title = ""
    @State private var editingDates = false
    @State private var confirmDelete = false
    @State private var preview: PreviewTarget?
    @State private var saving: Double?
    @State private var lastError: String?
    @State private var nasLoading = false

    var body: some View {
        if let v = model.vacation(vacationID) {
            content(v)
        } else {
            ContentUnavailableView("Holiday deleted", systemImage: "sun.horizon")
        }
    }

    private func content(_ v: Vacation) -> some View {
        List {
            Section {
                TextField("Title", text: $title)
                    .font(.headline)
                    .onSubmit { model.updateVacation(v.id) { $0.title = title } }
                LabeledContent("Dates", value: model.dates(of: v))
                Button("Change dates", systemImage: "calendar") { editingDates = true }
                if v.isRunning {
                    Button("End holiday", systemImage: "flag.checkered") { model.endVacation() }
                }
            }
            daysSection(v)
            absenceSection(v)
            presentationSection(v)
            Section {
                Button("Delete holiday", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } footer: {
                Text("Notes, track and photos stay; only the holiday and its settings go.")
            }
        }
        .navigationTitle(model.title(of: v))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { title = v.title ?? "" }
        .onDisappear {
            if title != (v.title ?? "") { model.updateVacation(v.id) { $0.title = title } }
        }
        .task(id: refreshKey(v)) { await reload(v) }
        .sheet(isPresented: $editingDates) {
            NavigationStack { HolidayDatesSheet(vacation: v) }
        }
        .sheet(item: $preview) { target in
            NavigationStack {
                PresentationPreview(index: target.url)
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle(model.title(of: v))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { preview = nil } }
                    }
            }
        }
        .confirmationDialog("Delete this holiday?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                presentations.delete(v, model: model)
                model.updateVacation(v.id) { $0.deleted = true }
            }
        }
    }

    private func refreshKey(_ v: Vacation) -> String {
        "\(v.start.timeIntervalSince1970)|\(v.end?.timeIntervalSince1970 ?? 0)|\(model.notes.count)|\(Int(model.now.timeIntervalSince1970 / 600))|\(v.options.nasFolders.joined(separator: "|"))"
    }

    private func reload(_ v: Vacation) async {
        days = model.diary(v)
        let library = presentations.libraryMedia(for: v, now: model.now)
        media = library
        guard !v.options.nasFolders.isEmpty else { return }
        nasLoading = true
        let nas = await presentations.nasMedia(for: v, model: model)
        nasLoading = false
        media = (library + nas).sorted { $0.item.date < $1.item.date }
    }

    private func daysSection(_ v: Vacation) -> some View {
        let byDay = MediaMatcher.byDay(media.map(\.item), days: days)
        return Section("Diary") {
            ForEach(Array(days.enumerated()), id: \.element.day) { i, day in
                NavigationLink {
                    HolidayDayView(vacationID: v.id, day: day, number: i + 1,
                                   media: media.filter { m in byDay[day.day]?.contains(where: { $0.id == m.id }) == true })
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Day \(Int(i + 1)) · \(Fmt.day(model.calendar.date(day.day, hour: 12)))")
                            .font(.subheadline.weight(.semibold))
                        if !day.placeNames.isEmpty {
                            Text(day.placeNames.joined(separator: " → "))
                                .font(.subheadline)
                        }
                        Text(summary(day, photos: byDay[day.day]?.count ?? 0))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func summary(_ day: DiaryDay, photos: Int) -> String {
        var parts: [String] = []
        if day.distance >= 500 { parts.append(PresentationService.text(calendar: model.calendar).distance(day.distance)) }
        parts.append(day.notes.count == 1 ? String(localized: "1 note") : String(localized: "\(day.notes.count) notes"))
        parts.append(String(localized: "\(Int(photos)) photos and videos"))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func absenceSection(_ v: Vacation) -> some View {
        let open = model.vacationWorkdays(v)
        if !open.isEmpty, let type = model.vacationAbsenceType {
            Section {
                Button("Mark \(open.count) workdays as \(type.displayName)", systemImage: "calendar.badge.checkmark") {
                    model.markVacationAbsences(v)
                }
            } footer: {
                Text("For the employer version: workdays of the holiday without work and without an absence yet.")
            }
        }
    }

    private func presentationSection(_ v: Vacation) -> some View {
        let chosen = MediaMatcher.selected(media.map(\.item), options: v.options)
        let built = presentations.isBuilt(v, model: model)
        return Section {
            if !presentations.hasLibraryAccess {
                Button("Allow access to photos", systemImage: "photo.on.rectangle") {
                    Task {
                        _ = await presentations.requestLibraryAccess()
                        await reload(v)
                    }
                }
            }
            if presentations.hasLibraryAccess || !v.options.nasFolders.isEmpty {
                LabeledContent("Photos and videos", value: "\(chosen.count) / \(media.count)")
            }
            if presentations.hasLibraryAccess {
                Toggle("Favourites only", isOn: Binding(get: { v.options.favoritesOnly },
                                                        set: { on in model.updateVacation(v.id) { $0.favoritesOnly = on } }))
            }
            NavigationLink {
                NASFoldersView(vacationID: v.id)
            } label: {
                HStack {
                    Label("Photos on the NAS", systemImage: "externaldrive")
                    Spacer()
                    if nasLoading {
                        ProgressView()
                    } else if !v.options.nasFolders.isEmpty {
                        Text(verbatim: "\(v.options.nasFolders.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let nasError = presentations.nasError, !v.options.nasFolders.isEmpty {
                Text(nasError)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if presentations.isBuilding {
                ProgressView(value: presentations.progress) {
                    Text(presentations.status)
                        .font(.footnote)
                }
            } else {
                Button(built ? "Create again" : "Create presentation", systemImage: "play.rectangle.on.rectangle") {
                    Task {
                        do {
                            let folder = try await presentations.build(v, model: model)
                            preview = PreviewTarget(url: folder.appendingPathComponent("index.html"))
                        } catch {
                            model.message = String(localized: "The presentation could not be created: \(error.localizedDescription)")
                        }
                    }
                }
                if !presentations.status.isEmpty {
                    Text(presentations.status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if built && !presentations.isBuilding {
                let folder = presentations.folder(for: v, model: model)
                Button("Show", systemImage: "eye") { preview = PreviewTarget(url: folder.appendingPathComponent("index.html")) }
                ShareLink(item: presentations.zip(for: v, model: model)) {
                    Label("Share as zip", systemImage: "square.and.arrow.up")
                }
                if !model.backup.targets(model: model).isEmpty {
                    if let saving {
                        ProgressView(value: saving) { Text("Copying to your folder…").font(.footnote) }
                    } else {
                        Button("Save to backup folder", systemImage: "externaldrive") { save(folder) }
                    }
                }
                if let lastError {
                    Text(lastError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("Presentation")
        } footer: {
            Text("A folder with index.html that opens in any browser, also offline: a story per day and a slideshow for the TV. It is in Files › On My iPhone › Waybook › Holidays; \"Save to backup folder\" copies it to Waybook/holidays on your NAS.")
        }
    }

    private func save(_ folder: URL) {
        lastError = nil
        saving = 0
        Task {
            do {
                try await model.backup.saveHoliday(folder, model: model) { saving = $0 }
                model.message = String(localized: "The presentation is in Waybook/holidays/\(folder.lastPathComponent).")
            } catch {
                lastError = error.localizedDescription
            }
            saving = nil
        }
    }
}

/// Start and end of a holiday, corrected.
struct HolidayDatesSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let vacation: Vacation
    @State private var start = Date()
    @State private var end = Date()

    var body: some View {
        Form {
            DatePicker("Start", selection: $start, in: ...model.now)
            if vacation.end != nil {
                DatePicker("End", selection: $end, in: start...model.now)
            }
        }
        .navigationTitle("Dates")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    model.updateVacation(vacation.id) { e in
                        e.start = start
                        if vacation.end != nil { e.end = end }
                    }
                    dismiss()
                }
            }
        }
        .onAppear {
            start = vacation.start
            end = vacation.end ?? model.now
        }
    }
}

/// One day of a holiday: its map, stops, notes and photos (tap a photo to leave it out of
/// the presentation).
struct HolidayDayView: View {
    @EnvironmentObject private var model: AppModel
    let vacationID: String
    let day: DiaryDay
    let number: Int
    let media: [LibraryMedia]
    @State private var writing = false
    @State private var openNote: Note?

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 4)]

    var body: some View {
        List {
            if day.route.count >= 2 || !day.stops.isEmpty {
                Section {
                    DiaryMap(day: day)
                        .frame(height: 260)
                        .listRowInsets(EdgeInsets())
                }
            }
            if !day.stops.isEmpty {
                Section("Stops") {
                    ForEach(Array(day.stops.enumerated()), id: \.offset) { i, stop in
                        HStack {
                            Text(verbatim: "\(i + 1)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(.blue, in: Circle())
                            Text(stop.name ?? String(localized: "Unknown place"))
                            Spacer()
                            Text("\(Fmt.time(stop.start))–\(Fmt.time(stop.end))")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                ForEach(notes) { note in
                    Button {
                        openNote = note
                    } label: {
                        NoteRow(note: note)
                    }
                    .buttonStyle(.plain)
                }
                Button("Write an entry", systemImage: "square.and.pencil") { writing = true }
                if model.calendar.dayKey(model.now) == day.day {
                    Button("Dictate", systemImage: "mic.fill") { model.showDictation = true }
                }
            } header: {
                Text("Diary")
            }
            if !media.isEmpty, let v = model.vacation(vacationID) {
                Section {
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(media) { m in
                            let excluded = v.options.excludedMedia.contains(m.id) || (v.options.favoritesOnly && !m.item.favorite)
                            MediaThumbnail(media: m)
                                .aspectRatio(1, contentMode: .fill)
                                .overlay(alignment: .bottomLeading) {
                                    if m.item.isVideo {
                                        Image(systemName: "video.fill")
                                            .font(.caption)
                                            .foregroundStyle(.white)
                                            .padding(4)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: excluded ? "circle" : "checkmark.circle.fill")
                                        .foregroundStyle(Color.white, excluded ? Color.clear : Color.blue)
                                        .padding(4)
                                }
                                .opacity(excluded ? 0.4 : 1)
                                .onTapGesture { toggle(m, in: v) }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                } header: {
                    Text("Photos and videos")
                } footer: {
                    Text("Tap to leave one out of the presentation, or to take it back in.")
                }
            }
        }
        .navigationTitle(String(localized: "Day \(Int(number))"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $writing) {
            NavigationStack { DiaryEntrySheet(range: day.interval) }
        }
        .sheet(item: $openNote) { note in
            NavigationStack { NoteDetail(note: note) }
        }
    }

    /// Fresh from the model, so new and edited notes show at once.
    private var notes: [Note] {
        model.notes.filter { day.interval.contains($0.date) }.sorted { $0.date < $1.date }
    }

    private func toggle(_ m: LibraryMedia, in v: Vacation) {
        model.updateVacation(v.id) { e in
            if let i = e.excludedMedia.firstIndex(of: m.id) {
                e.excludedMedia.remove(at: i)
            } else {
                e.excludedMedia.append(m.id)
            }
        }
    }
}

/// The day's route and its numbered stops.
struct DiaryMap: View {
    let day: DiaryDay

    var body: some View {
        Map(initialPosition: .automatic) {
            if day.route.count >= 2 {
                MapPolyline(coordinates: day.route.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                    .stroke(.orange, lineWidth: 4)
            }
            ForEach(Array(day.stops.enumerated()), id: \.offset) { i, stop in
                Marker(stop.name ?? "\(i + 1)", monogram: Text(verbatim: "\(i + 1)"),
                       coordinate: CLLocationCoordinate2D(latitude: stop.lat, longitude: stop.lon))
                    .tint(.blue)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }
}

/// A photo or video of the library or the NAS.
struct MediaThumbnail: View {
    let media: LibraryMedia

    var body: some View {
        switch media.source {
        case .library(let asset):
            AssetThumbnail(asset: asset)
        case .nas(let file):
            NASThumbnail(file: file)
        }
    }
}

/// The cached preview of a NAS file, or a symbol when there is none.
struct NASThumbnail: View {
    let file: NASFile

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                if let url = file.thumbnail, let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: file.item.isVideo ? "video" : "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "externaldrive.fill")
                    .font(.caption2)
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .padding(4)
            }
    }
}

struct AssetThumbnail: View {
    @EnvironmentObject private var presentations: PresentationService
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: asset.localIdentifier) {
                image = await presentations.thumbnail(asset, side: 240)
            }
    }
}

/// A typed diary entry; on a past day at a chosen time within it.
struct DiaryEntrySheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let range: DateInterval
    @State private var text = ""
    @State private var date = Date()

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 160)
            }
            if !range.contains(model.now) {
                DatePicker("Time", selection: $date, in: range.start...max(range.start, range.end.addingTimeInterval(-60)))
            }
        }
        .navigationTitle("Diary entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    model.addTypedNote(text, at: range.contains(model.now) ? model.now : date)
                    dismiss()
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear {
            // A past day: noon, or its last moment if the holiday ended earlier.
            date = min(max(range.start, range.start.addingTimeInterval(12 * 3600)), range.end.addingTimeInterval(-60))
        }
    }
}

struct PreviewTarget: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// The built presentation as a browser shows it, straight from its folder.
struct PresentationPreview: UIViewRepresentable {
    let index: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
