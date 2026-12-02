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
    /// Held while a recognition runs: released, iOS may end it without ever calling back, and
    /// the note would stay "converting" for good (and block every later one).
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?

    /// Not in the background: recognition may be refused there, and a dictation that arrives
    /// from the watch then waits until the app is opened. While the app comes to the front its
    /// state can still read "inactive", which is fine.
    func processPending() {
        guard !running, let model, !model.isDemo, UIApplication.shared.applicationState != .background else { return }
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
                    let text = try await transcribe(url: url, language: note.language, duration: note.duration)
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

    private func transcribe(url: URL, language: String, duration: TimeInterval?) async throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { throw TranscriptionError.missingAudio }
        let locale = Locale(identifier: language == "en" ? "en-US" : "de-DE")
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw TranscriptionError.unsupportedLanguage
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw TranscriptionError.notOnDevice(language)
        }
        recognizer.defaultTaskHint = .dictation
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let once = Resumer()
        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result, result.isFinal {
                once.resume(.success(result.bestTranscription.formattedString))
            } else if let error {
                once.resume(.failure(error))
            }
        }
        self.recognizer = recognizer
        self.task = task
        // A recognition that never reports back must not hold up the notes after it.
        let limit = max(60, (duration ?? 60) * 3)
        let timeout = Task {
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled else { return }
            task.cancel()
            once.resume(.failure(TranscriptionError.timedOut))
        }
        defer {
            timeout.cancel()
            self.recognizer = nil
            self.task = nil
        }
        return try await withCheckedThrowingContinuation { once.set($0) }
    }

    enum TranscriptionError: LocalizedError {
        case unsupportedLanguage
        case notOnDevice(String)
        case missingAudio
        case timedOut

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage:
                return String(localized: "This language can't be transcribed.")
            case .missingAudio:
                return String(localized: "The recording isn't on this iPhone (yet).")
            case .timedOut:
                return String(localized: "The transcription didn't finish. Try again.")
            case .notOnDevice(let lang):
                let name = lang == "en" ? String(localized: "English") : String(localized: "German")
                return String(localized: "On-device recognition for \(name) isn't available yet. Add \(name) under Settings › General › Keyboard › Dictation Languages, then retry.")
            }
        }
    }
}

/// Resumes a continuation exactly once, whichever comes first: the recognizer's result, its
/// error or the timeout; a result that arrives before the continuation exists is kept.
private final class Resumer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var early: Result<String, Error>?
    private var done = false

    func set(_ c: CheckedContinuation<String, Error>) {
        lock.lock()
        if let early {
            lock.unlock()
            c.resume(with: early)
            return
        }
        continuation = c
        lock.unlock()
    }

    func resume(_ result: Result<String, Error>) {
        lock.lock()
        guard !done else {
            lock.unlock()
            return
        }
        done = true
        if let c = continuation {
            continuation = nil
            lock.unlock()
            c.resume(with: result)
        } else {
            early = result
            lock.unlock()
        }
    }
}
