import Foundation
import Speech
import UIKit
import WaybookKit

/// Turns dictations into text with Apple's on-device recognizer. `requiresOnDeviceRecognition`
/// guarantees the audio never leaves the phone; if the language model isn't on the device,
/// the note fails with an explanation and keeps its audio for a later retry.
@MainActor
final class Transcriber {
    weak var model: AppModel?
    private var running = false

    /// Only while the app is in front: recognition may be refused in the background, and a
    /// dictation that arrives from the watch then simply waits until the app is opened.
    func processPending() {
        guard !running, let model, !model.isDemo, UIApplication.shared.applicationState == .active else { return }
        let pending = model.notes.filter { $0.transcriptState == .pending && $0.audioFile != nil }
        guard !pending.isEmpty else { return }
        running = true
        Task {
            defer { running = false }
            guard await Self.authorize() else {
                for note in pending {
                    fail(note, String(localized: "Speech recognition is not allowed. Settings › Waybook › Speech Recognition."))
                }
                return
            }
            for note in pending {
                guard let url = model.audioURL(for: note) else { continue }
                do {
                    let text = try await transcribe(url: url, language: note.language)
                    var done = note
                    done.text = text
                    done.transcriptState = .done
                    done.failureReason = nil
                    model.save(note: done)
                } catch {
                    fail(note, error.localizedDescription)
                }
            }
        }
    }

    func retry(_ note: Note) {
        var n = note
        n.transcriptState = .pending
        n.failureReason = nil
        model?.save(note: n)
        processPending()
    }

    private func fail(_ note: Note, _ reason: String) {
        var n = note
        n.transcriptState = .failed
        n.failureReason = reason
        model?.save(note: n)
    }

    private static func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { status in c.resume(returning: status == .authorized) }
            }
        default: return false
        }
    }

    private func transcribe(url: URL, language: String) async throws -> String {
        let locale = Locale(identifier: language == "en" ? "en-US" : "de-DE")
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw TranscriptionError.unsupportedLanguage
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw TranscriptionError.notOnDevice(language)
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        return try await withCheckedThrowingContinuation { continuation in
            var finished = false
            _ = recognizer.recognitionTask(with: request) { result, error in
                guard !finished else { return }
                if let result, result.isFinal {
                    finished = true
                    continuation.resume(returning: result.bestTranscription.formattedString)
                } else if let error {
                    finished = true
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    enum TranscriptionError: LocalizedError {
        case unsupportedLanguage
        case notOnDevice(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage:
                return String(localized: "This language can't be transcribed.")
            case .notOnDevice(let lang):
                let name = lang == "en" ? String(localized: "English") : String(localized: "German")
                return String(localized: "On-device recognition for \(name) isn't available yet. Add \(name) under Settings › General › Keyboard › Dictation Languages, then retry.")
            }
        }
    }
}
