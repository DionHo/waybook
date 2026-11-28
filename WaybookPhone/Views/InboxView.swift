import SwiftUI
import WaybookKit

/// Only what needs you: past days with detected entries and notes that failed.
struct InboxView: View {
    @EnvironmentObject private var model: AppModel
    @State private var openNote: Note?

    var body: some View {
        List {
            let failed = model.notes.filter { $0.transcriptState == .failed }
            if model.openDays.isEmpty && failed.isEmpty {
                ContentUnavailableView("Nothing to review", systemImage: "checkmark.circle",
                                       description: Text("Detected entries from past days and notes that need you show up here."))
            }
            if !model.openDays.isEmpty {
                Section("Days to check") {
                    ForEach(model.openDays, id: \.self) { day in
                        let open = model.timeline.openItems(in: model.calendar.dayInterval(day), now: model.now)
                        NavigationLink {
                            DayView(day: day)
                        } label: {
                            HStack {
                                Text(Fmt.day(model.calendar.date(day, hour: 12)))
                                Spacer()
                                Chip(text: "\(open.count) detected", color: .orange, dashed: true)
                            }
                        }
                        .swipeActions {
                            Button("Confirm", systemImage: "checkmark") { model.apply([.confirm(open.map(\.id))]) }
                                .tint(.green)
                        }
                    }
                }
            }
            if !failed.isEmpty {
                Section("Notes") {
                    ForEach(failed) { note in
                        Button {
                            openNote = note
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                NoteRow(note: note)
                                if let reason = note.failureReason {
                                    Text(reason)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("Inbox")
        .sheet(item: $openNote) { note in
            NavigationStack { NoteDetail(note: note) }
        }
    }
}
