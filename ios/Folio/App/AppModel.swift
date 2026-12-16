import Foundation
import SwiftUI
import WidgetKit
import Observation

@MainActor @Observable
final class AppModel {
    var api: APIClient?
    var sources: [Source] = []
    var recent: [Entry] = []
    var recentErrors: [RecentError] = []
    var reading: [Book] = []
    var stats: Stats?
    var loading = false
    var error: String?
    /// The book currently open in the reader (full-screen).
    var openBook: OpenRequest?

    struct OpenRequest: Identifiable, Hashable { let book: Book; var forceRecap = false; var id: String { book.id } }

    init() {
        if let s = UserDefaults.standard.string(forKey: "serverURL"), let u = URL(string: s) {
            api = APIClient(base: u, token: Keychain.get("token") ?? "")
        }
    }

    var isConnected: Bool { api != nil }

    func connect(server: String, password: String) async throws {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), url.host != nil else { throw APIError.badURL }
        let client = APIClient(base: url, token: "")
        let auth: AuthInfo = try await client.send("/api/auth")
        if auth.required {
            struct Login: Encodable { let password: String }
            let t: TokenResponse = try await client.send("/api/login", method: "POST", body: Login(password: password))
            client.token = t.token
        }
        UserDefaults.standard.set(url.absoluteString, forKey: "serverURL")
        Keychain.set(client.token, for: "token")
        api = client
        await refresh()
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: "serverURL"); Keychain.delete("token")
        api = nil; sources = []; recent = []; reading = []; stats = nil
    }

    func refresh(force: Bool = false) async {
        guard let api else { return }
        loading = true; defer { loading = false }
        async let s: [Source] = api.send("/api/sources")
        async let r: RecentResponse = api.send("/api/recent?limit=40\(force ? "&refresh=1" : "")")
        async let b: [Book] = api.send("/api/books?status=reading")
        async let st: Stats = api.send("/api/stats?today=\(Self.today)")
        do { sources = try await s; error = nil } catch { handle(error) }
        do { let rr = try await r; recent = rr.items; recentErrors = rr.errors ?? [] } catch { handle(error) }
        do { reading = try await b } catch { handle(error) }
        do { stats = try await st } catch { handle(error) }
        await updateWidgets()
    }

    func handle(_ e: Error) {
        if case APIError.unauthorized = e { signOut(); return }
        if (e as? URLError)?.code == .cancelled { return }
        error = e.localizedDescription
    }

    static var today: String { let f = DateFormatter(); f.calendar = .init(identifier: .gregorian); f.locale = .init(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: .now) }

    /// Registers an OPDS entry with the server and opens it in the reader.
    func open(entry: Entry) async throws {
        guard let api, let sid = entry.sourceId else { return }
        struct Body: Encodable { let sourceId: Int; let entry: Entry }
        let book: Book = try await api.send("/api/books", method: "POST", body: Body(sourceId: sid, entry: entry))
        openBook = OpenRequest(book: book)
    }
    func open(bookId: String, recap: Bool = false) async {
        guard let api else { return }
        do { let b: Book = try await api.send("/api/books/\(bookId)"); openBook = OpenRequest(book: b, forceRecap: recap) } catch { handle(error) }
    }

    func updateWidgets() async {
        let cur = reading.first
        var snap = WidgetSnapshot(bookId: cur?.id, title: cur?.title, author: cur?.authors, percent: cur?.progress.percent ?? 0, chapter: cur?.progress.chapterTitle,
                                  streak: stats?.streak.current ?? 0, todayMinutes: stats?.today.minutes ?? 0, goalMinutes: stats?.today.goal ?? 20, updated: .now)
        if let cur, let api, !cur.coverUrl.isEmpty, let dest = WidgetSnapshot.coverURL {
            if let (data, _) = try? await api.session.data(for: api.authorized(api.url(cur.coverUrl))), let img = UIImage(data: data),
               let jpg = img.preparingThumbnail(of: CGSize(width: 300, height: 450))?.jpegData(compressionQuality: 0.8) {
                try? jpg.write(to: dest, options: .atomic)
            }
        } else if cur == nil, let dest = WidgetSnapshot.coverURL { try? FileManager.default.removeItem(at: dest) }
        snap.updated = .now
        snap.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
