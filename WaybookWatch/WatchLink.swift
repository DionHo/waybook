import Foundation
import WatchConnectivity
import WaybookKit

/// The watch end of WatchConnectivity. Events go as queued user-info transfers and
/// dictations as file transfers: both are delivered whenever the phone is back in reach,
/// even days later, so nothing recorded without the phone gets lost.
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    weak var model: WatchModel?

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    func activate() {
        guard let session, !WatchJournal.isDemo else { return }
        session.delegate = self
        session.activate()
    }

    var isReachable: Bool { session?.isReachable ?? false }

    /// Sending reads the journal files; one at a time, and never on the main thread, so the
    /// app stays responsive and two calls (button and WatchConnectivity callback) can't both
    /// hand over the same events.
    private let queue = DispatchQueue(label: "waybook.watchlink", qos: .utility)

    /// Hands everything not yet sent to WatchConnectivity.
    func sendPending() {
        queue.async { self.sendPendingNow() }
    }

    private func sendPendingNow() {
        guard let session, session.activationState == .activated else { return }
        let journal = WatchJournal.standard()
        let (events, notes) = journal.unsent()
        var sent = journal.sentIDs
        if !events.isEmpty, let data = try? WatchJournal.encoder.encode(events) {
            session.transferUserInfo([LinkKey.events: data])
            sent.formUnion(events.map(\.id))
        }
        // Text notes (the watch's own dictation) go like events: queued, delivered later.
        let texts = notes.filter { $0.audioFile == nil && $0.text != nil }
        if !texts.isEmpty, let data = try? WatchJournal.encoder.encode(texts) {
            session.transferUserInfo([LinkKey.notes: data])
            sent.formUnion(texts.map { "note-" + $0.id })
        }
        for note in notes {
            guard let file = note.audioFile,
                  let meta = try? WatchJournal.encoder.encode(note) else { continue }
            let url = journal.directory.appendingPathComponent("audio").appendingPathComponent(file)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            session.transferFile(url, metadata: [LinkKey.note: meta])
            sent.insert("note-" + note.id)
        }
        journal.setSent(sent)
        sendTrack(journal: journal, session: session)
    }

    private func sendTrack(journal: WatchJournal, session: WCSession) {
        let since = journal.trackSentUntil
        guard let store = try? journal.store() else { return }
        let points = store.track(from: since.addingTimeInterval(1), to: Date())
        guard let last = points.last, let data = try? WatchJournal.encoder.encode(points) else { return }
        session.transferUserInfo([LinkKey.track: data])
        journal.trackSentUntil = last.t
    }

    func requestSnapshot() {
        guard let session, session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([LinkKey.request: true], replyHandler: { reply in
            if let data = reply[LinkKey.snapshot] as? Data { self.received(snapshotData: data) }
        }, errorHandler: nil)
    }

    private func received(snapshotData data: Data) {
        guard let snapshot = try? WatchJournal.decoder.decode(WatchSnapshot.self, from: data) else { return }
        WatchJournal.standard().save(snapshot: snapshot)
        Task { @MainActor in self.model?.refresh() }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        // First, so the "not nearby" line goes away whatever the rest takes.
        let reachable = session.isReachable
        Task { @MainActor in self.model?.phoneReachable = reachable }
        if let data = session.receivedApplicationContext[LinkKey.snapshot] as? Data {
            received(snapshotData: data)
        }
        sendPending()
        requestSnapshot()
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let data = applicationContext[LinkKey.snapshot] as? Data {
            received(snapshotData: data)
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.model?.phoneReachable = reachable }
        if reachable {
            sendPending()
            requestSnapshot()
        }
    }

    /// A failed transfer goes back into the queue for the next attempt.
    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard error != nil else { return }
        var unsent: [String] = []
        if let data = userInfoTransfer.userInfo[LinkKey.events] as? Data,
           let events = try? WatchJournal.decoder.decode([JournalEvent].self, from: data) {
            unsent += events.map(\.id)
        }
        if let data = userInfoTransfer.userInfo[LinkKey.notes] as? Data,
           let notes = try? WatchJournal.decoder.decode([Note].self, from: data) {
            unsent += notes.map { "note-" + $0.id }
        }
        guard !unsent.isEmpty else { return }
        queue.async {
            let journal = WatchJournal.standard()
            journal.setSent(journal.sentIDs.subtracting(unsent))
        }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        if error == nil {
            // The phone has it now; the watch's storage is small.
            try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
            return
        }
        guard let data = fileTransfer.file.metadata?[LinkKey.note] as? Data,
              let note = try? WatchJournal.decoder.decode(Note.self, from: data) else { return }
        queue.async {
            let journal = WatchJournal.standard()
            journal.setSent(journal.sentIDs.subtracting(["note-" + note.id]))
        }
    }
}
