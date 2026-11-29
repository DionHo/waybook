import CryptoKit
import Foundation
import Security

/// A WebDAV server as backup target, e.g. the Synology's WebDAV Server package. Talks only to
/// the address the user entered (their own NAS); the password stays in the keychain.
@MainActor
final class WebDAVTarget: BackupTarget {
    static let passwordKey = "webdav-password"

    let base: URL
    private let auth: WebDAVAuth
    private let session: URLSession
    private var made = Set<String>()

    init(base: URL, user: String, password: String, pinned: String?) {
        self.base = base
        auth = WebDAVAuth(user: user, password: password, pinned: pinned)
        session = URLSession(configuration: .ephemeral, delegate: auth, delegateQueue: nil)
    }

    /// The backup server; nil while none is set up.
    convenience init?(settings: AppSettings) {
        guard let base = Self.address(settings.webdavURL), !settings.webdavUser.isEmpty else { return nil }
        self.init(base: base, user: settings.webdavUser, password: Keychain.get(Self.passwordKey) ?? "", pinned: settings.webdavPinned)
    }

    /// An http(s) address with a host.
    static func address(_ text: String) -> URL? {
        guard let base = URL(string: text.trimmingCharacters(in: .whitespaces)), let scheme = base.scheme?.lowercased(),
              scheme == "https" || scheme == "http", base.host != nil else { return nil }
        return base
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    func open() async throws {
        let (_, r) = try await send("PROPFIND", url(""), headers: ["Depth": "0"])
        guard r.statusCode == 207 else { throw WebDAVError.status(r.statusCode) }
    }

    func close() {}

    private func url(_ path: String, directory: Bool = false) -> URL {
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return base }
        var u = base
        for (i, p) in parts.enumerated() {
            u = u.appendingPathComponent(p, isDirectory: directory && i == parts.count - 1)
        }
        return u
    }

    private func send(_ method: String, _ url: URL, body: Data? = nil, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.httpBody = body
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        // Sent up front as UTF-8 (what DSM compares against): URLSession's own Basic sign-in
        // doesn't promise an encoding for umlauts, ß or € in a password.
        request.setValue(auth.basicAuthorization, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw WebDAVError.status(0) }
            if http.statusCode == 401 { throw WebDAVError.unauthorized }
            return (data, http)
        } catch let error as URLError {
            if let fingerprint = auth.seen { throw WebDAVError.untrusted(fingerprint) }
            switch error.code {
            case .cannotFindHost, .cannotConnectToHost, .timedOut, .notConnectedToInternet, .networkConnectionLost, .dnsLookupFailed:
                throw WebDAVError.unreachable
            default:
                throw error
            }
        }
    }

    func makeDirectory(_ path: String) async throws {
        var prefix = ""
        for part in path.split(separator: "/") {
            prefix += prefix.isEmpty ? String(part) : "/\(part)"
            if made.contains(prefix) { continue }
            let (_, r) = try await send("MKCOL", url(prefix, directory: true))
            // 405: it exists already.
            guard [200, 201, 301, 405].contains(r.statusCode) else { throw WebDAVError.status(r.statusCode) }
            made.insert(prefix)
        }
    }

    func write(_ data: Data, to path: String) async throws {
        let (_, r) = try await send("PUT", url(path), body: data, headers: ["Content-Type": "application/octet-stream"])
        guard [200, 201, 204].contains(r.statusCode) else { throw WebDAVError.status(r.statusCode) }
    }

    func read(_ path: String) async throws -> Data? {
        let (data, r) = try await send("GET", url(path))
        if r.statusCode == 404 { return nil }
        guard r.statusCode == 200 else { throw WebDAVError.status(r.statusCode) }
        return data
    }

    /// The first `bytes` of a file, for its metadata; nil if it doesn't exist.
    func read(_ path: String, bytes: Int) async throws -> Data? {
        let (data, r) = try await send("GET", url(path), headers: ["Range": "bytes=0-\(bytes - 1)"])
        if r.statusCode == 404 { return nil }
        guard r.statusCode == 206 || r.statusCode == 200 else { throw WebDAVError.status(r.statusCode) }
        return data.count > bytes ? data.prefix(bytes) : data
    }

    /// A whole file into a temporary file of its own (videos are too big for memory).
    func download(_ path: String) async throws -> URL {
        var request = URLRequest(url: url(path), timeoutInterval: 120)
        request.setValue(auth.basicAuthorization, forHTTPHeaderField: "Authorization")
        do {
            let (file, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse else { throw WebDAVError.status(0) }
            if http.statusCode == 401 { throw WebDAVError.unauthorized }
            guard http.statusCode == 200 else { throw WebDAVError.status(http.statusCode) }
            let out = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "." + (path as NSString).pathExtension)
            try FileManager.default.moveItem(at: file, to: out)
            return out
        } catch let error as URLError {
            if let fingerprint = auth.seen { throw WebDAVError.untrusted(fingerprint) }
            switch error.code {
            case .cannotFindHost, .cannotConnectToHost, .timedOut, .notConnectedToInternet, .networkConnectionLost, .dnsLookupFailed:
                throw WebDAVError.unreachable
            default:
                throw error
            }
        }
    }

    func list(_ path: String) async throws -> [RemoteItem] {
        let dir = url(path, directory: true)
        let (data, r) = try await send("PROPFIND", dir, headers: ["Depth": "1", "Content-Type": "application/xml"])
        if r.statusCode == 404 { return [] }
        guard r.statusCode == 207 else { throw WebDAVError.status(r.statusCode) }
        let parser = MultistatusParser()
        let xml = XMLParser(data: data)
        xml.shouldProcessNamespaces = true
        xml.delegate = parser
        xml.parse()
        let own = dir.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return parser.items.compactMap { item in
            guard let u = URL(string: item.href, relativeTo: base) else { return nil }
            let p = u.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard p != own, !u.lastPathComponent.isEmpty else { return nil }
            return RemoteItem(name: u.lastPathComponent, size: item.size, isDirectory: item.collection, modified: item.modified)
        }
    }

    func delete(_ path: String) async throws {
        let (_, r) = try await send("DELETE", url(path, directory: true))
        guard [200, 204, 404].contains(r.statusCode) else { throw WebDAVError.status(r.statusCode) }
    }
}

enum WebDAVError: LocalizedError {
    case unreachable, unauthorized, untrusted(String), status(Int)

    var errorDescription: String? {
        switch self {
        case .unreachable: return String(localized: "The NAS isn't reachable right now. Waybook tries again the next time you open it.")
        case .unauthorized: return String(localized: "The NAS refused the user name or password.")
        case .untrusted: return String(localized: "The NAS shows a certificate this iPhone doesn't know yet. Check and trust it under Settings › NAS (WebDAV).")
        // Int(…) marks the number for tools/extract_strings.py (%lld, as Xcode keys it).
        case .status(let code): return String(localized: "The NAS answered with error \(Int(code)).")
        }
    }
}

/// Sign-in and certificate checks. A NAS usually has its own (self-signed) certificate: its
/// fingerprint is shown once and, if the user trusts it, pinned; nothing else is accepted.
final class WebDAVAuth: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let user: String
    private let password: String
    private let pinned: String?
    private let lock = NSLock()
    private var _seen: String?

    /// The fingerprint of a certificate that was refused.
    var seen: String? {
        lock.lock()
        defer { lock.unlock() }
        return _seen
    }

    init(user: String, password: String, pinned: String?) {
        self.user = user
        self.password = password
        self.pinned = pinned
    }

    var basicAuthorization: String {
        "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, task: nil, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, task: task, completionHandler)
    }

    private func handle(_ challenge: URLAuthenticationChallenge, task: URLSessionTask?,
                        _ completion: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = space.serverTrust else { return completion(.performDefaultHandling, nil) }
            if SecTrustEvaluateWithError(trust, nil) { return completion(.performDefaultHandling, nil) }
            let fingerprint = Self.fingerprint(trust)
            if let fingerprint, fingerprint == pinned { return completion(.useCredential, URLCredential(trust: trust)) }
            lock.lock()
            _seen = fingerprint
            lock.unlock()
            completion(.cancelAuthenticationChallenge, nil)
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodDefault:
            // A second challenge means the password was wrong: let the 401 through. So does a
            // Basic challenge to the header sent up front, so a wrong password costs one failed
            // attempt (DSM's auto block counts them), not two.
            if challenge.previousFailureCount > 0 { return completion(.performDefaultHandling, nil) }
            if space.authenticationMethod == NSURLAuthenticationMethodHTTPBasic,
               task?.currentRequest?.value(forHTTPHeaderField: "Authorization") != nil {
                return completion(.performDefaultHandling, nil)
            }
            completion(.useCredential, URLCredential(user: user, password: password, persistence: .forSession))
        default:
            completion(.performDefaultHandling, nil)
        }
    }

    static func fingerprint(_ trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return nil }
        let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
        return digest.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}

/// The parts of a PROPFIND answer the backup needs.
final class MultistatusParser: NSObject, XMLParserDelegate {
    struct Item {
        var href = ""
        var size = 0
        var collection = false
        var modified: Date?
    }

    /// "Sun, 29 Nov 2026 04:01:58 GMT" (RFC 1123).
    private static let httpDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    private(set) var items: [Item] = []
    private var current: Item?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        if elementName == "response" { current = Item() }
        if elementName == "collection" { current?.collection = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "href": current?.href = value
        case "getcontentlength": current?.size = Int(value) ?? 0
        case "getlastmodified": current?.modified = Self.httpDate.date(from: value)
        case "response":
            if let current { items.append(current) }
            current = nil
        default: break
        }
    }
}

/// The WebDAV password, kept on this device only.
enum Keychain {
    private static let service = "io.github.dionho.waybook"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // Readable in the background after the first unlock, never synced off this device.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
