import AVFoundation
import SwiftUI
import WaybookKit

/// Read, correct and confirm a transcript; listen to the recording.
struct NoteDetail: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @StateObject private var player = RecordingPlayer()
    @State private var confirmDelete = false
    let note: Note

    init(note: Note) {
        self.note = note
        _text = State(initialValue: note.text ?? "")
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Recorded", value: "\(Fmt.day(note.date)), \(Fmt.time(note.date))")
                LabeledContent("Language", value: note.language == "en" ? String(localized: "English") : String(localized: "German"))
                if let d = note.duration {
                    LabeledContent("Length", value: "\(Int(d)) s")
                }
            }
            switch note.transcriptState {
            case .pending:
                Section {
                    Label("Transcribing on this iPhone…", systemImage: "hourglass")
                    Button("Transcribe now", systemImage: "waveform") { model.transcriber.processPending() }
                }
            case .failed:
                Section {
                    Text(note.failureReason ?? String(localized: "Unknown error"))
                        .foregroundStyle(.red)
                    Button("Try again", systemImage: "arrow.clockwise") {
                        model.transcriber.retry(note)
                        dismiss()
                    }
                }
            case .done:
                Section("Text") {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                }
            }
            if let url = model.audioURL(for: note), FileManager.default.fileExists(atPath: url.path) {
                Section {
                    Button(player.isPlaying ? "Stop" : "Play recording",
                           systemImage: player.isPlaying ? "stop.fill" : "play.fill") {
                        player.toggle(url)
                    }
                    if let failure = player.failure {
                        Text(failure)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            Section {
                Button("Delete note", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle("Note")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            if note.transcriptState == .done {
                ToolbarItem(placement: .confirmationAction) {
                    Button(note.confirmed && text == note.text ? "Done" : "Confirm") {
                        var n = note
                        n.text = text
                        n.confirmed = true
                        model.save(note: n)
                        dismiss()
                    }
                }
            }
        }
        .confirmationDialog("Delete this note and its recording?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                model.delete(note: note)
                dismiss()
            }
        }
        .onDisappear { player.stop() }
    }
}

/// Plays a dictation through the speaker, also with the silent switch on. The audio session
/// is set up and activated here, and a failure is shown instead of silence.
@MainActor
final class RecordingPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var failure: String?
    private var player: AVAudioPlayer?

    func toggle(_ url: URL) {
        if isPlaying {
            stop()
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.volume = 1
            guard p.prepareToPlay(), p.play() else { throw PlaybackError.couldNotStart }
            player = p
            isPlaying = true
            failure = nil
        } catch let error {
            stop()
            failure = String(localized: "The recording can't be played: \(error.localizedDescription)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let message = error?.localizedDescription ?? ""
        Task { @MainActor in
            self.stop()
            self.failure = String(localized: "The recording can't be played: \(message)")
        }
    }

    enum PlaybackError: LocalizedError {
        case couldNotStart
        var errorDescription: String? { String(localized: "The player didn't start.") }
    }
}

/// Dictate on the phone. German by default, English for a single note with one tap.
struct DictationSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = AudioRecorder()
    @State private var language = "de"
    @State private var noteID = WaybookID.make()
    @State private var startedAt = Date()
    @State private var failed: String?

    private var fileName: String { "\(noteID).m4a" }
    private var url: URL { model.store.audioDirectory.appendingPathComponent(fileName) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Picker("Language", selection: $language) {
                    Text("Deutsch").tag("de")
                    Text("English").tag("en")
                }
                .pickerStyle(.segmented)
                .disabled(recorder.isRecording)

                Text(String(format: "%d:%02d", Int(recorder.elapsed) / 60, Int(recorder.elapsed) % 60))
                    .font(.system(size: 48, weight: .light, design: .rounded).monospacedDigit())

                Capsule()
                    .fill(.tint)
                    .frame(width: 40 + 200 * recorder.level, height: 8)
                    .animation(.easeOut(duration: 0.1), value: recorder.level)

                Button {
                    recorder.isRecording ? finish() : start()
                } label: {
                    Image(systemName: recorder.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.system(size: 84))
                        .foregroundStyle(recorder.isRecording ? .red : .accentColor)
                }
                .accessibilityLabel(recorder.isRecording ? Text("Stop") : Text("Record"))

                if let failed {
                    Text(failed).foregroundStyle(.red).multilineTextAlignment(.center)
                }
                Text("The recording stays on your devices and is transcribed on this iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding(24)
            .navigationTitle("Dictate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if recorder.isRecording { recorder.stop() }
                        try? FileManager.default.removeItem(at: url)
                        dismiss()
                    }
                }
            }
            .onAppear { language = model.settings.dictationLanguage }
        }
    }

    private func start() {
        Task {
            guard await AudioRecorder.requestPermission() else {
                failed = String(localized: "Microphone access is off. Settings › Waybook › Microphone.")
                return
            }
            do {
                startedAt = model.now
                try recorder.start(to: url)
            } catch {
                failed = error.localizedDescription
            }
        }
    }

    private func finish() {
        let duration = recorder.stop()
        model.addDictation(id: noteID, startedAt: startedAt, language: language, duration: duration, fileName: fileName)
        dismiss()
    }
}
