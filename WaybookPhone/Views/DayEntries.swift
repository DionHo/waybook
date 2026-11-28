import SwiftUI
import WaybookKit

/// The entries and notes of one day, in time order. Tapping an entry opens the editor.
struct DayEntriesSection: View {
    @EnvironmentObject private var model: AppModel
    let day: DayKey
    @State private var editing: Segment?
    @State private var openNote: Note?

    private enum Item: Identifiable {
        case segment(Segment)
        case note(Note)

        var id: String {
            switch self {
            case .segment(let s): return "s-" + s.id
            case .note(let n): return "n-" + n.id
            }
        }

        var date: Date {
            switch self {
            case .segment(let s): return s.start
            case .note(let n): return n.date
            }
        }
    }

    private var items: [Item] {
        (model.segments(on: day).map(Item.segment) + model.notes(on: day).map(Item.note))
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        Section {
            if items.isEmpty {
                Text("Nothing recorded.")
                    .foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                switch item {
                case .segment(let seg):
                    Button {
                        if !seg.isRunning { editing = seg }
                    } label: {
                        SegmentRow(segment: seg)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .leading) {
                        if seg.state == .detected && !seg.isRunning {
                            Button("Confirm", systemImage: "checkmark") { model.apply([.confirm([seg.id])]) }
                                .tint(.green)
                        }
                    }
                case .note(let note):
                    Button {
                        openNote = note
                    } label: {
                        NoteRow(note: note)
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Entries")
        } footer: {
            if model.segments(on: day).contains(where: { $0.state == .detected && !$0.isRunning }) {
                Text("Dashed entries were detected automatically. Swipe right to confirm, or tap to correct.")
            }
        }
        .sheet(item: $editing) { seg in
            NavigationStack { SegmentEditor(original: seg) }
        }
        .sheet(item: $openNote) { note in
            NavigationStack { NoteDetail(note: note) }
        }
    }
}

struct SegmentRow: View {
    @EnvironmentObject private var model: AppModel
    let segment: Segment

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(Fmt.time(segment.start))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 60, alignment: .leading)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: segment.transport?.symbol ?? segment.kind.symbol)
                    .foregroundStyle(segment.kind.color)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let label = segment.label {
                        Text(label)
                            .font(.caption)
                            .foregroundStyle(segment.kind.color)
                    }
                }
                Spacer(minLength: 0)
                Text(Fmt.duration(segment.duration(now: model.now)))
                    .font(.subheadline.monospacedDigit())
            }
            .padding(8)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10)
                if segment.state == .detected {
                    shape.strokeBorder(segment.kind.color, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                } else {
                    shape.fill(segment.kind.color.opacity(0.14))
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var title: String {
        var parts: [String] = []
        switch segment.kind {
        case .work: parts.append(segment.isHomeOffice ? String(localized: "Home office") : String(localized: "Work"))
        case .travel: parts.append(String(localized: "Travel"))
        case .break: parts.append(String(localized: "Break"))
        case .private: parts.append(String(localized: "Private"))
        }
        if !segment.isHomeOffice, let place = model.placeName(segment.placeID) { parts.append(place) }
        return parts.joined(separator: " · ")
    }

    private var detail: String {
        var parts = [Fmt.span(segment, now: model.now)]
        if segment.isRunning { parts.append(String(localized: "running")) }
        if segment.state == .detected { parts.append(String(localized: "detected")) }
        if segment.kind == .travel, segment.transport == .car {
            switch segment.drove {
            case true?: parts.append(String(localized: "you drove"))
            case false?: parts.append(String(localized: "passenger"))
            case nil: break
            }
        }
        return parts.joined(separator: " · ")
    }
}

struct NoteRow: View {
    @EnvironmentObject private var model: AppModel
    let note: Note

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(Fmt.time(note.date))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 60, alignment: .leading)
            Image(systemName: note.audioFile == nil ? "text.bubble" : "waveform")
                .foregroundStyle(.tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                switch note.transcriptState {
                case .done:
                    Text("„\(note.text ?? "")“")
                        .font(.callout)
                    // "Die letzte halbe Stunde X, davor …": the times it refers to.
                    ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                        Text(verbatim: "\(span(piece)) \(piece.text)")
                            .font(.caption)
                            .foregroundStyle(.tint)
                    }
                case .pending:
                    Text("Transcribing…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                case .failed:
                    Text("Transcription failed")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
                Text("\(note.language.uppercased()) · \(note.device == .watch ? String(localized: "watch") : String(localized: "iPhone"))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private var pieces: [DescriptionPiece] {
        guard let text = note.text, note.transcriptState == .done else { return [] }
        return DescriptionTimes.pieces(text, at: note.date, calendar: model.calendar)
    }

    private func span(_ p: DescriptionPiece) -> String {
        "\(p.start.map(Fmt.time) ?? "")–\(p.end.map(Fmt.time) ?? "")"
    }
}
