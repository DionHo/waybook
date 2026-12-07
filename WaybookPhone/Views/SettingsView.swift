import CoreLocation
import SwiftUI
import UniformTypeIdentifiers
import WaybookKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var location: LocationService
    @State private var editingPlace: Place?
    /// One file importer for both uses: SwiftUI presents only one per view reliably.
    @State private var importer = ImporterMode.folder
    @State private var showImporter = false
    @State private var importText: String?
    @State private var confirmErase = false
    @State private var archive: URL?
    @State private var exchanging = false
    @State private var makingArchive = false

    var body: some View {
        Form {
            placesSection
            permissionsSection
            promptsSection
            Section {
                Toggle("Detect business trips", isOn: $model.settings.tripDetection)
                Stepper("Beyond \(Int(model.settings.tripMinDistanceKm)) km from home and work sites",
                        value: $model.settings.tripMinDistanceKm, in: 5...100, step: 5)
            } header: {
                Text("Business trips")
            } footer: {
                Text("During a trip the GPS records the route (the blue indicator shows when). Transport is guessed on this iPhone from speed and railway lines.")
            }
            Section {
                NavigationLink {
                    TimeOffView()
                } label: {
                    Label("Time off", systemImage: "calendar")
                }
                NavigationLink {
                    HolidaysView()
                } label: {
                    Label("Holidays", systemImage: "sun.horizon")
                }
            } footer: {
                Text("Vacation and other absences planned ahead; holidays with diary and presentations for family and friends.")
            }
            Section {
                Toggle("Ask on workday mornings at home", isOn: $model.settings.morningQuestion)
                DatePicker("Ask at", selection: Binding(
                    get: { model.calendar.date(model.today, hour: model.settings.morningMinute / 60, minute: model.settings.morningMinute % 60) },
                    set: { model.settings.morningMinute = model.calendar.minutesSinceMidnight($0) }),
                           displayedComponents: .hourAndMinute)
                    .disabled(!model.settings.morningQuestion)
            } header: {
                Text("Home office")
            } footer: {
                Text("Also reminds you when home office is still running after you left home, or at 20:00.")
            }
            Section("Dictation") {
                Picker("Default language", selection: $model.settings.dictationLanguage) {
                    Text("Deutsch").tag("de")
                    Text("English").tag("en")
                }
            }
            backupSection
            EmployerSettingsSection()
            BreakSettingsSection()
            workLogSection
            Section {
                NavigationLink {
                    CalendarSettingsView()
                } label: {
                    Label("Meetings from Calendar", systemImage: "calendar")
                }
            } footer: {
                Text("Your work calendar on this iPhone: meetings become descriptions, and policy breaks stay out of them.")
            }
            Section {
                Button("Delete all data", systemImage: "trash", role: .destructive) { confirmErase = true }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(versionText)
                    Text("Railway lines and stations © OpenStreetMap contributors (ODbL). Airports: OurAirports. Towns: GeoNames (CC BY 4.0).")
                }
            }
        }
        .navigationTitle("Settings")
        .sheet(item: $editingPlace) { place in
            NavigationStack { PlaceEditor(place: place) }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: importer == .folder ? [.folder] : [.plainText, .text, .data]) { result in
            guard case .success(let url) = result else { return }
            switch importer {
            case .folder:
                do {
                    try model.backup.setFolder(url, model: model)
                    Task { await model.backup.backupFolder(model: model) }
                } catch {
                    model.message = error.localizedDescription
                }
            case .log:
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    importText = text
                } else {
                    model.message = String(localized: "The file could not be read as text.")
                }
            }
        }
        .sheet(item: Binding(get: { importText.map(ImportText.init) }, set: { importText = $0?.text })) { item in
            NavigationStack { ImportView(text: item.text) }
        }
        .confirmationDialog("Delete all entries, notes and places on this iPhone? Backups in your folder stay.",
                            isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { model.eraseAll() }
        }
    }

    private var placesSection: some View {
        Section {
            ForEach(model.places) { place in
                Button {
                    editingPlace = place
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text(place.name).foregroundStyle(.primary)
                            Text(place.kind.title).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: place.kind.symbol)
                    }
                }
            }
            if !model.places.contains(where: { $0.id == Place.homeID }) {
                Button("Set up Home", systemImage: "house") {
                    editingPlace = Place(id: Place.homeID, name: String(localized: "Home"), kind: .home, latitude: 0, longitude: 0, radius: 120)
                }
            }
            if !model.places.contains(where: { $0.id == Place.officeID }) {
                Button("Set up Office", systemImage: "building.2") {
                    editingPlace = Place(id: Place.officeID, name: String(localized: "Office"), kind: .workSite, latitude: 0, longitude: 0)
                }
            }
            Button("Add a place", systemImage: "plus") {
                editingPlace = Place(id: WaybookID.make(), name: "", kind: .workSite, latitude: 0, longitude: 0)
            }
        } header: {
            Text("Places")
        } footer: {
            Text("Arriving at and leaving work sites starts and stops work automatically.")
        }
    }

    private var permissionsSection: some View {
        Group {
            Section {
                LabeledContent("Location") {
                    Text(locationText).foregroundStyle(location.canMonitorInBackground ? .green : .orange)
                }
                if !location.canMonitorInBackground {
                    Button("Allow location access") { location.requestPermission() }
                }
            } footer: {
                Text("\"Always\" lets Waybook notice arriving at and leaving your places while it is closed. Your location stays on this iPhone.")
            }
            Section {
                Toggle("Live Activity while working", isOn: Binding(get: { model.settings.liveActivity },
                                                                    set: { model.settings.liveActivity = $0; model.rebuild() }))
            } footer: {
                Text("Shows the running entry on the Lock Screen. iOS also puts it into the watch's Smart Stack.")
            }
        }
    }

    private var locationText: String {
        switch location.authorization {
        case .authorizedAlways: return String(localized: "Always")
        case .authorizedWhenInUse: return String(localized: "While using (geofences need Always)")
        case .denied, .restricted: return String(localized: "Off")
        default: return String(localized: "Not asked yet")
        }
    }

    private var promptsSection: some View {
        Section {
            // Rebuilt on change, so a pending reminder goes away at once and the watch follows.
            Toggle("Dictation reminders", isOn: Binding(get: { model.settings.prompts.enabled },
                                                        set: { model.settings.prompts.enabled = $0; model.rebuild() }))
            if model.settings.prompts.enabled {
                Toggle("Ask when work ends", isOn: Binding(get: { model.settings.prompts.workEndEnabled },
                                                           set: { model.settings.prompts.workEndEnabled = $0; model.rebuild() }))
                Toggle("Ask while working without a note", isOn: Binding(get: { model.settings.prompts.noteGapEnabled },
                                                                         set: { model.settings.prompts.noteGapEnabled = $0; model.rebuild() }))
                if model.settings.prompts.noteGapEnabled {
                    let gap = model.settings.prompts.noteGap
                    Stepper("After \(Fmt.interval(gap)) without a note",
                            onIncrement: noteGapAction(PromptSettings.longerNoteGap(than: gap)),
                            onDecrement: noteGapAction(PromptSettings.shorterNoteGap(than: gap)))
                }
                Button("Allow notifications") {
                    Task { _ = await model.prompts.requestPermission() }
                }
                if let muted = model.settings.prompts.mutedUntil, muted > model.now {
                    LabeledContent("Muted until", value: "\(Fmt.day(muted)), \(Fmt.time(muted))")
                    Button("Unmute") { model.settings.prompts.mutedUntil = nil }
                }
            }
        } header: {
            Text("Dictation prompts")
        } footer: {
            Text("Reminders on the iPhone and the watch to describe your work. No prompt right after you dictated; work ending after 20:00 is asked about the next morning.")
        }
    }

    /// nil at either end, which greys out that half of the stepper. Rebuilt so the pending
    /// reminder moves to the new time at once.
    private func noteGapAction(_ gap: TimeInterval?) -> (() -> Void)? {
        guard let gap else { return nil }
        return {
            model.settings.prompts.noteGap = gap
            model.rebuild()
        }
    }

    private var backupSection: some View {
        Section {
            Button(model.settings.backupFolderName.map { String(localized: "Folder: \($0)") } ?? String(localized: "Choose backup folder"),
                   systemImage: "folder") {
                importer = .folder
                showImporter = true
            }
            if model.settings.backupBookmark != nil {
                Button("Back up now", systemImage: "arrow.up.doc") { Task { await model.backup.backupFolder(model: model) } }
                if let last = model.settings.lastBackup {
                    LabeledContent("Last backup", value: "\(Fmt.day(last)), \(Fmt.time(last))")
                }
                if let error = model.settings.lastBackupError {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            NavigationLink {
                WebDAVSettingsView()
            } label: {
                LabeledContent {
                    Text(model.settings.webdavURL.isEmpty ? String(localized: "Off") : (URL(string: model.settings.webdavURL)?.host ?? ""))
                } label: {
                    Label("NAS (WebDAV)", systemImage: "externaldrive.connected.to.line.below")
                }
            }
            Button(makingArchive ? String(localized: "Creating…") : String(localized: "Create backup file"), systemImage: "doc.zipper") {
                makingArchive = true
                Task {
                    do {
                        archive = try model.backup.makeArchive(model: model)
                    } catch {
                        model.message = error.localizedDescription
                    }
                    makingArchive = false
                }
            }
            .disabled(makingArchive)
            if let archive {
                ShareLink(item: archive) {
                    Label("Save backup file…", systemImage: "square.and.arrow.up")
                }
            }
        } header: {
            Text("Backup")
        } footer: {
            Text("iOS doesn't let apps write into folders of storage apps like Synology Drive or OneDrive. Choose a folder on this iPhone, one on your NAS connected in Files (••• › Connect to Server), or set up the NAS over WebDAV, which also works away from home. Waybook copies its data once a day when you open it. The backup file can be saved anywhere, OneDrive too.")
        }
    }

    private var workLogSection: some View {
        Section {
            Button("Exchange with PC", systemImage: "qrcode.viewfinder") { exchanging = true }
                .sheet(isPresented: $exchanging) { PCExchangeView() }
            if let last = model.settings.lastPCExchange {
                LabeledContent("Last exchange", value: "\(Fmt.day(last)), \(Fmt.time(last))")
            }
            NavigationLink {
                ExportView()
            } label: {
                Label("Export work log", systemImage: "square.and.arrow.up")
            }
            Button("Import corrections", systemImage: "square.and.arrow.down") {
                importer = .log
                showImporter = true
            }
        } header: {
            Text("Work PC")
        } footer: {
            Text("Exchange with PC scans the companion's code: over Wi-Fi both directions go in one step, encrypted; without a shared network the corrections come as a series of QR codes. The file route (email, OneDrive) works too.")
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Waybook \(short) (\(build))"
    }
}

private enum ImporterMode {
    case folder, log
}

private struct ImportText: Identifiable {
    let text: String
    var id: Int { text.hashValue }
}

/// Name, kind and circles of a place. "Use my location" or tap the map.
struct PlaceEditor: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var location: LocationService
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Place
    @State private var locating = false
    @State private var confirmDelete = false
    /// The circle that taps, "Use my location" and the radius slider change.
    @State private var selected = 0

    init(place: Place) {
        _draft = State(initialValue: place)
    }

    private var hasPosition: Bool { draft.latitude != 0 || draft.longitude != 0 }
    private var isFixed: Bool { draft.id == Place.homeID || draft.id == Place.officeID }
    private var current: Int { min(selected, draft.circles.count - 1) }

    private var radius: Binding<Double> {
        Binding(get: { draft.circles[current].radius }, set: { value in
            var circle = draft.circles[current]
            circle.radius = value
            draft.setCircle(current, to: circle)
        })
    }

    /// Next to the selected circle, touching it; a tap on the map then puts it in place.
    private func addCircle() {
        let base = draft.circles[current]
        let metres = base.radius + 150
        let east = metres / (111_320 * max(0.1, cos(base.latitude * .pi / 180)))
        draft.areas.append(PlaceArea(latitude: base.latitude, longitude: base.longitude + east, radius: 150))
        selected = draft.circles.count - 1
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft.name)
                if !isFixed {
                    Picker("Kind", selection: $draft.kind) {
                        ForEach([PlaceKind.workSite, .customer, .private], id: \.self) { kind in
                            Label(kind.title, systemImage: kind.symbol).tag(kind)
                        }
                    }
                }
            }
            Section {
                PlaceMap(place: $draft, selected: $selected)
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
                if draft.circles.count > 1 {
                    Picker("Circle", selection: $selected) {
                        ForEach(draft.circles.indices, id: \.self) { i in
                            Text(verbatim: "\(i + 1)").tag(i)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Button(locating ? "Locating…" : "Use my location", systemImage: "location.fill") {
                    locating = true
                    Task {
                        if let loc = await location.currentLocation() {
                            var circle = draft.circles[current]
                            circle.latitude = loc.coordinate.latitude
                            circle.longitude = loc.coordinate.longitude
                            draft.setCircle(current, to: circle)
                        }
                        locating = false
                    }
                }
                .disabled(locating)
                VStack(alignment: .leading) {
                    Text("Radius \(Int(draft.circles[current].radius)) m")
                    Slider(value: radius, in: 100...1000, step: 10)
                }
                if hasPosition {
                    Button("Add a circle", systemImage: "plus.circle") { addCircle() }
                }
                if current > 0 {
                    Button("Remove this circle", systemImage: "minus.circle", role: .destructive) {
                        let index = current
                        draft.areas.remove(at: index - 1)
                        selected = index - 1
                    }
                }
            } footer: {
                Text("Tap the map to move the selected circle. A large site can have several circles, each with its own radius; inside any of them counts as being there. iOS watches 20 circles for all places together. The map tiles come from Apple; your position is not sent.")
            }
            if model.places.contains(where: { $0.id == draft.id }) && !isFixed {
                Section {
                    Button("Delete place", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(draft.name.isEmpty ? String(localized: "Place") : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    model.save(place: draft)
                    location.requestPermission()
                    Task { _ = await model.prompts.requestPermission() }
                    dismiss()
                }
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || !hasPosition)
            }
        }
        .confirmationDialog("Delete \(draft.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                model.delete(place: draft)
                dismiss()
            }
        }
    }
}
