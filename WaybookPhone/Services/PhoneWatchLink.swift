import Foundation
import WatchConnectivity
import WaybookKit

/// The phone end of WatchConnectivity: receives the watch's events and dictations, sends
/// back a snapshot after every change. Bluetooth / Wi-Fi only, no server involved.
final class PhoneWatchLink: NSObject, WCSessionDelegate {
    weak var model: AppModel?
    private var lastSent: Data?

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(snapshot: WatchSnapshot) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let data = try? Self.encoder.encode(snapshot), data != lastSent else { return }
        do {
            try session.updateApplicationContext([LinkKey.snapshot: data])
            lastSent = data
        } catch {
            // The next change sends again.
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.model?.rebuild() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Switching to another watch: reactivate for the new one.
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let data = userInfo[LinkKey.track] as? Data,
           let points = try? Self.decoder.decode([TrackPoint].self, from: data) {
            Task { @MainActor in self.model?.receive(watchTrack: points) }
        }
        if let data = userInfo[LinkKey.notes] as? Data,
           let notes = try? Self.decoder.decode([Note].self, from: data) {
            Task { @MainActor in self.model?.receiveWatchTextNotes(notes) }
        }
        guard let data = userInfo[LinkKey.events] as? Data,
              let events = try? Self.decoder.decode([JournalEvent].self, from: data) else { return }
        Task { @MainActor in self.model?.receive(events) }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let meta = file.metadata?[LinkKey.note] as? Data,
              let note = try? Self.decoder.decode(Note.self, from: meta),
              let fileName = note.audioFile else { return }
        // The file is deleted when this method returns, so it has to move right now.
        let audioDir = MainActorStore.audioDirectory
        let target = audioDir.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: file.fileURL, to: target)
        } catch {
            return
        }
        Task { @MainActor in self.model?.receiveWatchNote(note) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message[LinkKey.request] != nil else {
            replyHandler([:])
            return
        }
        Task { @MainActor in
            guard let model = self.model else {
                replyHandler([:])
                return
            }
            let snapshot = WatchSnapshot.make(timeline: model.timeline, events: model.store.events, places: model.places,
                                              notes: model.notes, calendar: model.calendar, now: model.now,
                                              vacation: model.vacations.running, prompts: model.settings.prompts)
            if let data = try? Self.encoder.encode(snapshot) {
                replyHandler([LinkKey.snapshot: data])
            } else {
                replyHandler([:])
            }
        }
    }
}

/// The audio folder, readable from WatchConnectivity's background queue (the store's path
/// never changes after launch).
enum MainActorStore {
    static var audioDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Waybook/audio", isDirectory: true)
    }
}
