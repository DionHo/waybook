import CryptoKit
import Foundation
import WaybookKit

/// The exchange with the PC companion over the local network, and the QR series without
/// one. Mirrors companion/src-tauri/src/exchange.rs: "WBX1 <url> <key> <token>" from the
/// companion's code; the work log goes in and the corrections come back in one request,
/// both sealed with AES-256-GCM under the code's key (nonce + ciphertext + tag).
enum PCExchange {
    struct Pair {
        let url: URL
        let key: SymmetricKey
        let token: String

        init?(_ code: String) {
            let parts = code.split(separator: " ").map(String.init)
            guard parts.count == 4, parts[0] == "WBX1", let url = URL(string: parts[1]),
                  let key = Data(base64URL: parts[2]), key.count == 32, !parts[3].isEmpty else { return nil }
            self.url = url
            self.key = SymmetricKey(data: key)
            self.token = parts[3]
        }
    }

    enum Failure: LocalizedError {
        case unreachable
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .unreachable:
                return String(localized: "The PC isn't reachable. Same Wi-Fi? A firewall on the work PC may block it; then use the QR codes or a file.")
            case .refused(let reason):
                return String(localized: "The PC didn't accept the log: \(reason)")
            }
        }
    }

    /// Sends `log`, returns the corrections.
    static func run(_ pair: Pair, log: String) async throws -> String {
        guard let sealed = try AES.GCM.seal(Data(log.utf8), using: pair.key).combined else { throw Failure.refused("encryption") }
        var request = URLRequest(url: pair.url.appendingPathComponent("exchange"), timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue(pair.token, forHTTPHeaderField: "X-Waybook-Token")
        request.httpBody = sealed
        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cannotConnectToHost, .cannotFindHost, .timedOut, .networkConnectionLost, .notConnectedToInternet:
                throw Failure.unreachable
            default:
                throw error
            }
        }
        let (data, response) = result
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let opened = (try? AES.GCM.SealedBox(combined: data)).flatMap { try? AES.GCM.open($0, using: pair.key) }
        let text = opened.map { String(decoding: $0, as: UTF8.self) }
        guard status == 200, let text else { throw Failure.refused(text ?? "HTTP \(status)") }
        return text
    }

    /// The log for the PC: the last five weeks, private data anonymised.
    @MainActor
    static func log(model: AppModel) -> String {
        let end = model.calendar.dayInterval(containing: model.now).end
        let range = DateInterval(start: end.addingTimeInterval(-35 * 24 * 3600), end: end)
        return WorkLogWriter(calendar: model.calendar, anonymizePrivate: true)
            .write(timeline: model.timeline, places: model.places, notes: model.workNotes, range: range,
                   exportedAt: model.now, device: .phone)
    }
}

/// The corrections as a series of QR codes: "WB1:<id>:<index>:<count>:<base64 chunk>".
struct QRSeries: Equatable {
    let id: String
    let count: Int
    private(set) var parts: [Int: String] = [:]

    init?(first code: String) {
        guard let c = QRSeries.chunk(code) else { return nil }
        id = c.id
        count = c.count
        parts[c.index] = c.payload
    }

    static func chunk(_ code: String) -> (id: String, index: Int, count: Int, payload: String)? {
        let p = code.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard p.count == 5, p[0] == "WB1", let i = Int(p[2]), let n = Int(p[3]), n > 0, (1...n).contains(i) else { return nil }
        return (p[1], i, n, p[4])
    }

    /// true when the code added something new to this series.
    mutating func add(_ code: String) -> Bool {
        guard let c = QRSeries.chunk(code), c.id == id, c.count == count, parts[c.index] == nil else { return false }
        parts[c.index] = c.payload
        return true
    }

    var complete: Bool { parts.count == count }

    var text: String? {
        guard complete else { return nil }
        let joined = (1...count).compactMap { parts[$0] }.joined()
        return Data(base64Encoded: joined).map { String(decoding: $0, as: UTF8.self) }
    }
}

extension Data {
    init?(base64URL s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        self.init(base64Encoded: b)
    }
}
