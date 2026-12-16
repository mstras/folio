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

    init(base: URL, token: String) {
        self.base = base; self.token = token
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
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

    // MARK: - Files

    static var booksDir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Books", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func localFile(for book: Book) -> URL {
        let ext = book.format == "audio" ? "m4b" : book.format
        return booksDir.appendingPathComponent("\(book.id).\(ext)")
    }

    /// Downloads the book file once and keeps it for offline reading.
    func download(_ book: Book, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let dest = Self.localFile(for: book)
        if FileManager.default.fileExists(atPath: dest.path) { return dest }
        let req = authorized(url("/api/books/\(book.id)/file"))
        let tmp = try await DownloadTask(request: req, progress: progress).run()
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        progress(1)
        return dest
    }
}

private final class DownloadTask: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let request: URLRequest
    let progress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    init(request: URLRequest, progress: @escaping @Sendable (Double) -> Void) { self.request = request; self.progress = progress }

    func run() async throws -> URL {
        try await withCheckedThrowingContinuation { c in
            continuation = c
            let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            s.downloadTask(with: request).resume()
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
        session.finishTasksAndInvalidate()
    }
    private func finish(_ r: Result<URL, Error>) { continuation?.resume(with: r); continuation = nil }
}

/// Minimal Keychain storage for the server token.
enum Keychain {
    static func set(_ value: String, for key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        var add = q; add[kSecValueData as String] = Data(value.utf8); add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func delete(_ key: String) { SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key] as CFDictionary) }
}
