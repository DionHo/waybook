import SwiftUI
import WaybookKit

/// Edit, split, merge, confirm or delete one entry; also used to add a new one
/// (`original == nil`).
struct SegmentEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let original: Segment?
    @State private var draft: Segment
    @State private var splitAt: Date
    @State private var confirmDelete = false

    init(original: Segment) {
        self.original = original
        _draft = State(initialValue: original)
        let end = original.end ?? original.start
        _splitAt = State(initialValue: original.start.addingTimeInterval(end.timeIntervalSince(original.start) / 2))
    }

    /// A new entry on `day`, prefilled with a sensible slot.
    init(newOn day: DayKey, calendar: WaybookCalendar) {
        original = nil
        let start = calendar.date(day, hour: 9)
        _draft = State(initialValue: Segment(id: "", start: start, end: start.addingTimeInterval(3600), kind: .work,
                                             state: .edited, source: .phone))
        _splitAt = State(initialValue: start)
    }

    private var isNew: Bool { original == nil }

    private var endBinding: Binding<Date> {
        Binding(get: { draft.end ?? draft.start }, set: { draft.end = $0 })
    }

    var body: some View {
        Form {
            Section {
                Picker("Kind", selection: $draft.kind) {
                    ForEach(SegmentKind.allCases, id: \.self) { kind in
                        Label(kind.title, systemImage: kind.symbol).tag(kind)
                    }
                }
                DatePicker("Start", selection: $draft.start, displayedComponents: [.date, .hourAndMinute])
                DatePicker("End", selection: endBinding, in: draft.start..., displayedComponents: [.date, .hourAndMinute])
                Picker("Place", selection: $draft.placeID) {
                    Text("None").tag(String?.none)
                    ForEach(model.places) { place in
                        Label(place.name, systemImage: place.kind.symbol).tag(String?.some(place.id))
                    }
                }
            } footer: {
                Text("Duration \(Fmt.duration(endBinding.wrappedValue.timeIntervalSince(draft.start)))")
            }

            if draft.kind == .travel {
                Section("Travel") {
                    Picker("Transport", selection: $draft.transport) {
                        Text("Unknown").tag(TransportMode?.none)
                        ForEach(TransportMode.allCases, id: \.self) { mode in
                            Label(mode.title, systemImage: mode.symbol).tag(TransportMode?.some(mode))
                        }
                    }
                    if draft.transport == .car {
                        Picker("Driver", selection: $draft.drove) {
                            Text("Not answered").tag(Bool?.none)
                            Text("I drove").tag(Bool?.some(true))
                            Text("Passenger").tag(Bool?.some(false))
                        }
                    }
                }
            }

            Section("Label") {
                TextField("Optional, e.g. a project", text: Binding(
                    get: { draft.label ?? "" },
                    set: { draft.label = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }))
            }

            if let original, !isNew {
                Section {
                    LabeledContent("State") { Text(original.state.title) }
                    LabeledContent("Source") { Text(original.source.rawValue) }
                    if original.state == .detected {
                        Button("Confirm as it is", systemImage: "checkmark.circle") {
                            model.apply([.confirm([original.id])])
                            dismiss()
                        }
                    }
                }

                Section("Split") {
                    DatePicker("At", selection: $splitAt, in: original.start...(original.end ?? original.start),
                               displayedComponents: [.hourAndMinute])
                    Button("Split here", systemImage: "scissors") {
                        model.apply([.split(id: original.id, at: splitAt)])
                        dismiss()
                    }
                    Button("Merge with the next entry", systemImage: "arrow.triangle.merge") {
                        model.apply([.mergeWithNext(id: original.id)])
                        dismiss()
                    }
                }

                Section {
                    Button("Delete entry", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(isNew ? "New entry" : "Entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Add" : "Save") { save() }
                    .disabled(original == draft)
            }
        }
        .confirmationDialog("Delete this entry?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let original { model.apply([.delete(original.id)]) }
                dismiss()
            }
        }
    }

    private func save() {
        if draft.kind != .travel {
            draft.transport = nil
            draft.drove = nil
        } else if draft.transport != .car {
            draft.drove = nil
        }
        model.apply([isNew ? .add(draft) : .update(draft)])
        dismiss()
    }
}
