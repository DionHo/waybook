import AVFoundation
import Foundation

/// Records a dictation to an AAC file (16 kHz mono: small, and plenty for speech).
@MainActor
final class AudioRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: TimeInterval = 0
    /// 0…1, for a simple level meter.
    @Published private(set) var level: Double = 0

    private var recorder: AVAudioRecorder?
    private var timer: Timer?

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(to url: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        let r = try AVAudioRecorder(url: url, settings: settings)
        r.isMeteringEnabled = true
        guard r.record() else { throw RecorderError.couldNotStart }
        recorder = r
        isRecording = true
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Returns the recorded duration.
    @discardableResult
    func stop() -> TimeInterval {
        let duration = recorder?.currentTime ?? elapsed
        recorder?.stop()
        recorder = nil
        timer?.invalidate()
        timer = nil
        isRecording = false
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false)
        return max(duration, elapsed)
    }

    private func tick() {
        guard let r = recorder else { return }
        r.updateMeters()
        elapsed = r.currentTime
        // averagePower is -160…0 dB; speech sits roughly between -50 and -10.
        let db = Double(r.averagePower(forChannel: 0))
        level = min(1, max(0, (db + 50) / 40))
    }

    enum RecorderError: LocalizedError {
        case couldNotStart
        var errorDescription: String? { String(localized: "The microphone could not be started.") }
    }
}
