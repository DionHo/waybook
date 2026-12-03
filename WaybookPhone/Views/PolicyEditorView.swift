import SwiftUI
import WaybookKit

/// policy.yaml edited on the iPhone (SPEC 6.2): the same file as in Waybook/config, checked
/// while typing; it can only be saved without problems, so a typo can't reset the rules.
struct PolicyEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var original = ""
    @State private var issues: [LogIssue] = []
    @State private var saving = false
    @State private var confirmTemplate = false

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(minHeight: 420)
            } footer: {
                Text("Saved on this iPhone and in Waybook/config of your backup folder, so the PC sees the same rules. Durations like 8h, 30m, 1h30m; indent with spaces. The minimum break under Breaks still applies over the file.")
            }
            Section {
                if issues.isEmpty {
                    Label("No problems found.", systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                } else {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                        Text("Line \(issue.line): \(issue.message)")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                Button("Start again from the template", systemImage: "doc.text") { confirmTemplate = true }
            } footer: {
                if !issues.isEmpty {
                    Text("Fix the problems first; until then the saved rules stay.")
                }
            }
        }
        .navigationTitle(Text(verbatim: "policy.yaml"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(saving || !issues.isEmpty || Self.plain(text) == original)
            }
        }
        .onAppear {
            guard original.isEmpty else { return }
            original = model.policyText
            text = original
            check()
        }
        .onChange(of: text) { _, _ in check() }
        .confirmationDialog("Replace the text with the template?", isPresented: $confirmTemplate, titleVisibility: .visible) {
            Button("Replace", role: .destructive) { text = PolicySet.template }
        }
    }

    /// The keyboard may type typographic quotes, which YAML doesn't read as quotes.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{201E}", with: "\"").replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{2019}", with: "'")
    }

    private func check() {
        issues = PolicySet.parse(Self.plain(text)).1
    }

    private func save() {
        saving = true
        let cleaned = Self.plain(text)
        Task {
            await model.savePolicy(cleaned)
            saving = false
            dismiss()
        }
    }
}
