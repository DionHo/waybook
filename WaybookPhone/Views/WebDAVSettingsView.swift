import SwiftUI

/// Backups to the NAS over WebDAV (Synology: WebDAV Server package), at home or away.
struct WebDAVSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var testing = false
    @State private var status: String?
    @State private var untrusted: String?
    @State private var backingUp = false

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $address, prompt: Text(verbatim: "https://192.168.1.10:5006/waybook"))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("User", text: $user)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    // Without these, iOS capitalizes the first letter of a typed password
                    // behind the dots.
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
            } footer: {
                Text("Synology: Package Center › WebDAV Server, with HTTPS (port 5006). The address is the shared folder for Waybook, e.g. https://192.168.1.10:5006/waybook. Safest is a DSM user that may use only WebDAV and only this folder. The password stays in this iPhone's keychain.")
            }
            Section {
                Button(testing ? String(localized: "Testing…") : String(localized: "Save and test"), systemImage: "checkmark.circle") { save() }
                    .disabled(testing || address.trimmingCharacters(in: .whitespaces).isEmpty || user.isEmpty)
                if let status {
                    Text(status).font(.footnote)
                }
                if let pinned = model.settings.webdavPinned {
                    LabeledContent("Trusted certificate", value: String(pinned.prefix(23)) + "…")
                    Button("Forget the certificate", role: .destructive) { model.settings.webdavPinned = nil }
                }
            }
            if WebDAVTarget(settings: model.settings) != nil {
                Section {
                    Button(backingUp ? String(localized: "Backing up…") : String(localized: "Back up now"), systemImage: "arrow.up.doc") {
                        backingUp = true
                        Task {
                            await model.backup.backupWebDAV(model: model)
                            backingUp = false
                        }
                    }
                    .disabled(backingUp)
                    if let last = model.settings.lastWebdavBackup {
                        LabeledContent("Last backup", value: "\(Fmt.day(last)), \(Fmt.time(last))")
                    }
                    if let error = model.settings.lastWebdavError {
                        Text(error).foregroundStyle(.red).font(.footnote)
                    }
                }
                Section {
                    Button("Remove NAS", systemImage: "trash", role: .destructive) {
                        model.settings.webdavURL = ""
                        model.settings.webdavUser = ""
                        model.settings.webdavPinned = nil
                        model.settings.lastWebdavError = nil
                        Keychain.set(nil, for: WebDAVTarget.passwordKey)
                        address = ""
                        user = ""
                        password = ""
                        status = nil
                    }
                }
            }
        }
        .navigationTitle("NAS (WebDAV)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            address = model.settings.webdavURL
            user = model.settings.webdavUser
            password = Keychain.get(WebDAVTarget.passwordKey) ?? ""
        }
        .alert("Trust this certificate?", isPresented: Binding(get: { untrusted != nil }, set: { if !$0 { untrusted = nil } })) {
            Button("Trust") {
                model.settings.webdavPinned = untrusted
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
        model.settings.webdavURL = address.trimmingCharacters(in: .whitespaces)
        model.settings.webdavUser = user.trimmingCharacters(in: .whitespaces)
        // A pasted password can bring a line break along.
        password = password.trimmingCharacters(in: .newlines)
        Keychain.set(password, for: WebDAVTarget.passwordKey)
        test()
    }

    private func test() {
        guard let target = WebDAVTarget(settings: model.settings) else {
            status = String(localized: "Check the address: it starts with https:// (or http:// at home).")
            return
        }
        testing = true
        status = nil
        Task {
            do {
                try await target.open()
                status = String(localized: "Connected. Backups go there once a day.")
            } catch WebDAVError.untrusted(let fingerprint) {
                untrusted = fingerprint
            } catch {
                status = error.localizedDescription
            }
            testing = false
        }
    }
}
