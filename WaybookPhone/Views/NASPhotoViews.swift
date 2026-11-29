import SwiftUI
import WaybookKit

/// Where the photos on the NAS are and how to log in (SPEC 9.1): read over WebDAV like the
/// backup, by default with the backup's login.
struct NASPhotosSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var testing = false
    @State private var status: String?
    @State private var untrusted: String?

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $address, prompt: Text(verbatim: "https://192.168.1.10:5006/photo"))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("The WebDAV address of the folder with your photos, e.g. the shared folder photo, or homes/<name>/Photos for Synology Photos' personal space.")
            }
            Section {
                TextField("User", text: $user, prompt: Text("Same as the backup"))
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !user.trimmingCharacters(in: .whitespaces).isEmpty {
                    HStack {
                        Group {
                            if showPassword {
                                TextField("Password", text: $password)
                            } else {
                                SecureField("Password", text: $password)
                            }
                        }
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(showPassword ? Text("Hide password") : Text("Show password"))
                    }
                }
            } footer: {
                Text("Waybook only reads here. The backup user needs read access to the photo folder (DSM: Control Panel › Shared Folder › Edit › Permissions: Read only), or use a separate user that may only read.")
            }
            Section {
                Button(testing ? String(localized: "Testing…") : String(localized: "Save and test"), systemImage: "checkmark.circle") { save() }
                    .disabled(testing || address.trimmingCharacters(in: .whitespaces).isEmpty)
                if let status {
                    Text(status).font(.footnote)
                }
            }
        }
        .navigationTitle("Photos on the NAS")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            address = model.settings.nasPhotosURL
            user = model.settings.nasPhotosUser
            password = Keychain.get(NASPhotoSource.passwordKey) ?? ""
        }
        .alert("Trust this certificate?", isPresented: Binding(get: { untrusted != nil }, set: { if !$0 { untrusted = nil } })) {
            Button("Trust") {
                model.settings.nasPhotosPinned = untrusted
                untrusted = nil
                test()
            }
            Button("Cancel", role: .cancel) { untrusted = nil }
        } message: {
            Text(verbatim: String(localized: "The NAS shows its own certificate, which this iPhone can't check (usual for a NAS). Trust it only on your own network.")
                 + "\n\nSHA-256: " + (untrusted ?? ""))
        }
    }

    private func save() {
        model.settings.nasPhotosURL = address.trimmingCharacters(in: .whitespaces)
        model.settings.nasPhotosUser = user.trimmingCharacters(in: .whitespaces)
        Keychain.set(model.settings.nasPhotosUser.isEmpty ? nil : password.trimmingCharacters(in: .newlines),
                     for: NASPhotoSource.passwordKey)
        test()
    }

    private func test() {
        guard let target = NASPhotoSource.target(settings: model.settings) else {
            status = model.settings.nasPhotosUser.isEmpty && model.settings.webdavUser.isEmpty
                ? String(localized: "Set up the NAS backup first, or enter a user here.")
                : String(localized: "Check the address: it starts with https:// (or http:// at home).")
            return
        }
        testing = true
        status = nil
        Task {
            do {
                try await target.open()
                status = String(localized: "Connected. Choose folders on a holiday's screen.")
            } catch WebDAVError.untrusted(let fingerprint) {
                untrusted = fingerprint
            } catch {
                status = error.localizedDescription
            }
            testing = false
        }
    }
}

/// The NAS folders whose photos and videos count for one holiday.
struct NASFoldersView: View {
    @EnvironmentObject private var model: AppModel
    let vacationID: String
    @State private var browsing = false

    var body: some View {
        List {
            if !NASPhotoSource.isSetUp(model.settings) {
                Section {
                    NavigationLink {
                        NASPhotosSettingsView()
                    } label: {
                        Label("Set up photos on the NAS", systemImage: "externaldrive.badge.plus")
                    }
                }
            } else if let v = model.vacation(vacationID) {
                Section {
                    if v.options.nasFolders.isEmpty {
                        Text("No folders yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(v.options.nasFolders, id: \.self) { folder in
                        Label(folder.isEmpty ? "/" : folder, systemImage: "folder")
                            .swipeActions {
                                Button("Remove", role: .destructive) {
                                    model.updateVacation(vacationID) { $0.nasFolders.removeAll { $0 == folder } }
                                }
                            }
                    }
                    Button("Add folder", systemImage: "folder.badge.plus") { browsing = true }
                } footer: {
                    Text("Photos and videos in these folders and their subfolders that were taken during the holiday. Waybook reads the start of each file for its date and place, and the whole file only for the presentation.")
                }
                Section {
                    NavigationLink("NAS settings") { NASPhotosSettingsView() }
                }
            }
        }
        .navigationTitle("Photos on the NAS")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $browsing) {
            NavigationStack {
                NASFolderBrowser(path: "") { path in
                    model.updateVacation(vacationID) { e in
                        if !e.nasFolders.contains(path) { e.nasFolders.append(path) }
                    }
                    browsing = false
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { browsing = false } }
                }
            }
        }
    }
}

/// One folder level on the NAS; deeper levels are pushed, "Use this folder" picks one.
struct NASFolderBrowser: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var presentations: PresentationService
    let path: String
    let pick: (String) -> Void
    @State private var folders: [String]?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Text(error)
                    .foregroundStyle(.red)
            } else if let folders {
                if folders.isEmpty {
                    Text("No subfolders.")
                        .foregroundStyle(.secondary)
                }
                ForEach(folders, id: \.self) { name in
                    NavigationLink {
                        NASFolderBrowser(path: path.isEmpty ? name : path + "/" + name, pick: pick)
                    } label: {
                        Label(name, systemImage: "folder")
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(path.isEmpty ? String(localized: "NAS") : (path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Use this folder") { pick(path) }
            }
        }
        .task {
            do {
                folders = try await presentations.nas.folders(in: path, settings: model.settings)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
