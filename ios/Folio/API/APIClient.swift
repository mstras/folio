import Foundation
import Security

enum APIError: LocalizedError {
    case server(String), unauthorized, badURL
    var errorDescription: String? {
        switch self {
        case .server(let m): return m
        case .unauthorized: return "Your session expired. Please sign in again."
        case .badURL: return "That server address doesn't look right."
        }
    }
}

private struct ServerErrorBody: Decodable { let error: String }

final class APIClient: @unchecked Sendable {
    let base: URL
    var token: String
    let session: URLSession
    /// Set in standalone mode: requests are answered on the device instead of by a Folio server.
    let local: LocalBackend?
    var isLocal: Bool { local != nil }

    init(base: URL, token: String) {
        self.base = base; self.token = token; local = nil
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    init(local: LocalBackend) {
        base = URL(string: "folio-local://device")!; token = ""; self.local = local
        session = URLSession(configuration: .default)
    }

    /// The client for the mode the user picked: on-device, a Folio server, or nil before setup.
    static func current() -> APIClient? {
        switch UserDefaults.standard.string(forKey: "mode") {
        case "local": return APIClient(local: .shared)
        default:
            guard let s = UserDefaults.standard.string(forKey: "serverURL"), let u = URL(string: s) else { return nil }
            return APIClient(base: u, token: Keychain.get("token") ?? "")
        }
    }

    func url(_ path: String) -> URL {
        if let u = URL(string: path), u.scheme != nil { return u }
        let b = base.absoluteString.hasSuffix("/") ? String(base.absoluteString.dropLast()) : base.absoluteString
        return URL(string: b + (path.hasPrefix("/") ? path : "/" + path)) ?? base
    }

    func authorized(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        if !token.isEmpty { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return r
    }

    func send<T: Decodable>(_ path: String, method: String = "GET", body: (any Encodable)? = nil, as: T.Type = T.self) async throws -> T {
        if let local {
            let data = try await local.handle(method: method, path: path, body: try body.map { try JSONEncoder().encode($0) })
            return try JSONDecoder().decode(T.self, from: data)
        }
        var req = authorized(url(path))
        req.httpMethod = method
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data, res) = try await session.data(for: req)
        let code = (res as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.unauthorized }
        if !(200..<300).contains(code) {
            throw APIError.server((try? JSONDecoder().decode(ServerErrorBody.self, from: data).error) ?? "Server error (\(code))")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Raw bytes of an image or page path (covers, comic pages), with auth.
    func data(_ path: String) async throws -> Data {
        if let local { return try await local.data(path: path) }
        let (data, res) = try await session.data(for: authorized(url(path)))
        let code = (res as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(code) else { throw APIError.server("Server error (\(code))") }
        return data
    }

    // MARK: - Files

    static var booksDir: URL {
        var d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Books", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? d.setResourceValues(values)
        return d
    }
    static func localFile(for book: Book) -> URL { localFile(id: book.id, format: book.format) }
    static func localFile(id: String, format: String) -> URL {
        let ext = format == "audio" ? "m4b" : format
        return booksDir.appendingPathComponent("\(id).\(ext)")
    }
    static func locationsFile(id: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("loc-\(id).json")
    }
    static func isDownloaded(_ book: Book) -> Bool {
        let p = localFile(for: book).path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: p),
              let size = attrs[.size] as? NSNumber else { return false }
        return size.int64Value > 0
    }
    /// Hard-links a file on APFS (zero extra space, keeps source intact) with copy fallback.
    static func linkOrCopy(from old: URL, to new: URL) {
        let fm = FileManager.default
        guard old != new, fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        if (try? fm.linkItem(at: old, to: new)) == nil {
            try? fm.copyItem(at: old, to: new)
        }
    }
    static func removeLocalFile(for book: Book) {
        let fm = FileManager.default
        try? fm.removeItem(at: localFile(for: book))
        try? fm.removeItem(at: locationsFile(id: book.id))
        let pages = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Local/pages/\(book.id)", isDirectory: true)
        try? fm.removeItem(at: pages)
    }
    static func downloadedStorageBytes() -> Int64 {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dirs = [booksDir, caches.appendingPathComponent("Local/pages", isDirectory: true)]
        var total: Int64 = 0
        for d in dirs {
            guard let it = fm.enumerator(at: d, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else { continue }
            for case let u as URL in it {
                if let sz = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize { total += Int64(sz) }
            }
        }
        return total
    }
    static func clearDownloadedBooks() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        if let items = try? fm.contentsOfDirectory(at: booksDir, includingPropertiesForKeys: nil) {
            for u in items { try? fm.removeItem(at: u) }
        }
        try? fm.removeItem(at: caches.appendingPathComponent("Local/pages", isDirectory: true))
    }
    static func clearImageCache() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        try? fm.removeItem(at: caches.appendingPathComponent("Local/img", isDirectory: true))
    }

    /// Downloads the book file once and keeps it for offline reading.
    func download(_ book: Book, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let dest = Self.localFile(for: book)
        if Self.isDownloaded(book) { return dest }
        try? FileManager.default.removeItem(at: dest)
        if let local {
            try await local.download(bookId: book.id, to: dest, progress: progress)
            progress(1)
            return dest
        }
        let req = authorized(url("/api/books/\(book.id)/file"))
        let tmp = try await DownloadTask(request: req, progress: progress).run()
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        progress(1)
        return dest
    }
}

final class DownloadTask: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let request: URLRequest
    let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    init(request: URLRequest, progress: @escaping @Sendable (Double) -> Void) { self.request = request; self.progress = progress }

    func run() async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                lock.lock()
                if cancelled {
                    lock.unlock()
                    c.resume(throwing: CancellationError())
                    return
                }
                continuation = c
                let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
                let t = s.downloadTask(with: request)
                session = s
                task = t
                lock.unlock()
                t.resume()
            }
        } onCancel: {
            lock.lock()
            cancelled = true
            let t = task
            let s = session
            let c = continuation
            continuation = nil
            task = nil
            session = nil
            lock.unlock()
            t?.cancel()
            s?.invalidateAndCancel()
            c?.resume(throwing: CancellationError())
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { finish(.failure(APIError.server("Couldn't download the book (\(code))"))); return }
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do { try FileManager.default.moveItem(at: location, to: keep); finish(.success(keep)) } catch { finish(.failure(error)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
        else { finish(.failure(APIError.server("Download ended without a file"))) }
        session.finishTasksAndInvalidate()
    }
    private func finish(_ r: Result<URL, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        task = nil
        session = nil
        lock.unlock()
        c?.resume(with: r)
    }
}

/// Minimal Keychain storage. `synchronizable` items follow the user through iCloud Keychain.
enum Keychain {
    private static func base(_ key: String, _ sync: Bool) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.strasserco.folio", kSecAttrAccount as String: key,
         kSecAttrSynchronizable as String: sync ? kCFBooleanTrue! : kCFBooleanFalse!]
    }
    static func set(_ value: String, for key: String, synchronizable: Bool = false) {
        let q = base(key, synchronizable)
        SecItemDelete(q as CFDictionary)
        var add = q; add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = synchronizable ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ key: String, synchronizable: Bool = false) -> String? {
        var q = base(key, synchronizable); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return String(data: d, encoding: .utf8) }
        if !synchronizable { // items saved by 0.3.x had no service attribute
            let legacy: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            if SecItemCopyMatching(legacy as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return String(data: d, encoding: .utf8) }
        }
        return nil
    }
    static func delete(_ key: String, synchronizable: Bool = false) {
        SecItemDelete(base(key, synchronizable) as CFDictionary)
        if !synchronizable { SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key] as CFDictionary) }
    }
}
