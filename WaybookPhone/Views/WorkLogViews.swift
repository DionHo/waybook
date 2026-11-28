import SwiftUI
import WaybookKit

/// Writes the work log for the PC companion (private data anonymised) and shares it.
struct ExportView: View {
    @EnvironmentObject private var model: AppModel
    @State private var range = Range.thisWeek
    @State private var file: URL?

    enum Range: String, CaseIterable, Identifiable {
        case thisWeek, lastWeek, thisMonth, lastMonth
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .thisWeek: return "This week"
            case .lastWeek: return "Last week"
            case .thisMonth: return "This month"
            case .lastMonth: return "Last month"
            }
        }
    }

    private func interval(_ r: Range) -> DateInterval {
        let cal = model.calendar
        switch r {
        case .thisWeek: return cal.weekInterval(containing: model.now)
        case .lastWeek: return cal.weekInterval(containing: model.now.addingTimeInterval(-7 * 24 * 3600))
        case .thisMonth: return cal.monthInterval(containing: model.now)
        case .lastMonth:
            return cal.monthInterval(containing: cal.monthInterval(containing: model.now).start.addingTimeInterval(-3600))
        }
    }

    var body: some View {
        Form {
            Picker("Range", selection: $range) {
                ForEach(Range.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .onChange(of: range) { _, _ in file = nil }

            Section {
                if let file {
                    ShareLink(item: file) {
                        Label("Share \(file.lastPathComponent)", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Button("Create file", systemImage: "doc.badge.plus") { create() }
                }
            } footer: {
                Text("Private places and private entries are left out or anonymised. Coordinates are included only for workplaces.")
            }
        }
        .navigationTitle("Export work log")
    }

    private func create() {
        let i = interval(range)
        let text = WorkLogWriter(calendar: model.calendar, anonymizePrivate: true)
            .write(timeline: model.timeline, places: model.places, notes: model.workNotes, range: i,
                   exportedAt: model.now, device: .phone)
        let first = model.calendar.dayKey(i.start)
        let last = model.calendar.dayKey(i.end.addingTimeInterval(-1))
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Exports", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("waybook-\(first)_\(last).log")
            try text.write(to: url, atomically: true, encoding: .utf8)
            file = url
        } catch {
            model.message = error.localizedDescription
        }
    }
}

/// Shows what a corrected log would change, lets conflicts be decided, then applies it.
struct ImportView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let text: String
    @State private var plan: ImportPlan?
    @State private var takeFile: Set<String> = []

    var body: some View {
        Form {
            if let plan {
                Section("Changes") {
                    LabeledContent("Entry changes", value: "\(plan.edits.count)")
                    LabeledContent("Notes", value: "\(plan.notes.count)")
                    LabeledContent("Places", value: "\(plan.places.count)")
                    LabeledContent("Unchanged", value: "\(plan.unchanged)")
                }
                if !plan.conflicts.isEmpty {
                    Section {
                        ForEach(plan.conflicts) { c in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(Fmt.day(c.phone.start)).font(.caption).foregroundStyle(.secondary)
                                Text("iPhone: \(describe(c.phone))")
                                Text("File: \(describe(c.file))")
                                Picker("Keep", selection: Binding(
                                    get: { takeFile.contains(c.id) },
                                    set: { if $0 { takeFile.insert(c.id) } else { takeFile.remove(c.id) } })) {
                                    Text("iPhone").tag(false)
                                    Text("File").tag(true)
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                    } header: {
                        Text("Changed on both sides")
                    } footer: {
                        Text("These entries were changed on the iPhone after the export. Choose which version to keep.")
                    }
                }
                if !plan.issues.isEmpty {
                    Section("Skipped") {
                        ForEach(Array(plan.issues.enumerated()), id: \.offset) { _, issue in
                            Text(issue.line > 0 ? "Line \(issue.line): \(issue.message)" : issue.message)
                                .font(.footnote)
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Import corrections")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") {
                    if let plan { model.apply(plan: plan, takeFileFor: takeFile) }
                    dismiss()
                }
                .disabled(plan?.isEmpty ?? true)
            }
        }
        .onAppear { plan = model.importPlan(for: text).0 }
    }

    private func describe(_ s: Segment) -> String {
        var parts = ["\(Fmt.time(s.start))–\(s.end.map(Fmt.time) ?? "…")", s.kind.rawValue]
        if let p = model.placeName(s.placeID) { parts.append(p) }
        if let l = s.label { parts.append(l) }
        return parts.joined(separator: " · ")
    }
}
