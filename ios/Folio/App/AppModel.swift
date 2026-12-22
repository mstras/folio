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

    init() { api = APIClient.current() }

    var isConnected: Bool { api != nil }
    /// Standalone: libraries are reached straight from this device, without a Folio server.
    var isLocal: Bool { api?.isLocal == true }

    // MARK: - Modes

    /// Logs in to a Folio server and returns a client, without switching to it.
    func serverClient(server: String, password: String) async throws -> APIClient {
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
        return client
    }

    func connect(server: String, password: String) async throws {
        use(try await serverClient(server: server, password: password))
        await refresh()
    }

    private func use(_ client: APIClient) {
        UserDefaults.standard.set("server", forKey: "mode")
        UserDefaults.standard.set(client.base.absoluteString, forKey: "serverURL")
        Keychain.set(client.token, for: "token")
        api = client
        clear()
    }

    /// Standalone mode: add libraries on the phone; reading data stays on the device or syncs through iCloud.
    func startLocal(iCloud: Bool) async {
        UserDefaults.standard.set("local", forKey: "mode")
        UserDefaults.standard.set(iCloud ? "icloud" : "off", forKey: CloudSync.modeKey)
        api = APIClient(local: .shared)
        clear()
        if iCloud { await LocalBackend.shared.pullIfNeeded(force: true) }
        await refresh()
    }

    private var lastRefresh = Date.distantPast
    private var lastWidgetCoverKey: String?

    func signOut() {
        UserDefaults.standard.removeObject(forKey: "serverURL"); UserDefaults.standard.removeObject(forKey: "mode"); Keychain.delete("token")
        api = nil; clear()
        clearWidgets()
    }
    private func clear() {
        sources = []; recent = []; recentErrors = []; reading = []; stats = nil; error = nil; openBook = nil
        lastRefresh = .distantPast; lastWidgetCoverKey = nil
        ImageCache.shared.clear()
        AudioEngine.shared.reset()
    }
    private func clearWidgets() {
        if let dest = WidgetSnapshot.coverURL { try? FileManager.default.removeItem(at: dest) }
        WidgetSnapshot(bookId: nil, title: nil, author: nil, percent: 0, chapter: nil, streak: 0, todayMinutes: 0, goalMinutes: 20, updated: .now).save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func setSync(iCloud: Bool) async {
        UserDefaults.standard.set(iCloud ? "icloud" : "off", forKey: CloudSync.modeKey)
        if iCloud { await LocalBackend.shared.pullIfNeeded(force: true); await refresh() }
    }

    // MARK: - Data

    func refreshIfStale() async {
        guard openBook == nil, !loading, Date().timeIntervalSince(lastRefresh) > 30 else { return }
        await refresh()
    }

    func refresh(force: Bool = false) async {
        guard let api else { return }
        loading = true; defer { loading = false }
        lastRefresh = Date()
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
        if e is CancellationError || (e as? URLError)?.code == .cancelled { return }
        error = e.localizedDescription
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.calendar = .init(identifier: .gregorian); f.locale = .init(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    static var today: String { dayFormatter.string(from: .now) }

    /// Registers an OPDS entry on the backend and returns the Book ready to open.
    func prepare(entry: Entry) async throws -> Book? {
        guard let api, let sid = entry.sourceId else { return nil }
        struct Body: Encodable { let sourceId: Int; let entry: Entry }
        return try await api.send("/api/books", method: "POST", body: Body(sourceId: sid, entry: entry))
    }

    /// Registers an OPDS entry and opens it in the reader.
    func open(entry: Entry) async throws {
        if let book = try await prepare(entry: entry) { openBook = OpenRequest(book: book) }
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
            let key = "\(cur.id)|\(cur.coverUrl)"
            if lastWidgetCoverKey != key || !FileManager.default.fileExists(atPath: dest.path) {
                if let data = try? await api.data(cur.coverUrl), let img = UIImage(data: data),
                   let thumb = await img.byPreparingThumbnail(ofSize: CGSize(width: 300, height: 450)),
                   let jpg = thumb.jpegData(compressionQuality: 0.8) {
                    try? jpg.write(to: dest, options: .atomic)
                    lastWidgetCoverKey = key
                }
            }
        } else if cur == nil, let dest = WidgetSnapshot.coverURL {
            try? FileManager.default.removeItem(at: dest)
            lastWidgetCoverKey = nil
        }
        snap.updated = .now
        snap.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Moving between on-device mode and a Folio server

    struct MigrationReport { var libraries = 0, books = 0, sessions = 0, annotations = 0; var problems: [String] = []; var switched = true }

    /// Copies everything from standalone mode to a Folio server (libraries, books, progress, finished and
    /// archived dates, reading sessions, highlights, goals), then switches the app to that server.
    /// Data and downloaded files on the device are left intact so switching back finds everything again.
    func moveToServer(_ client: APIClient, progress: @escaping (String) -> Void) async -> MigrationReport {
        var report = MigrationReport()
        progress("Syncing latest iCloud changes…")
        await LocalBackend.shared.pullIfNeeded(force: true)
        let state = await LocalBackend.shared.snapshot()

        // Libraries (match existing by normalized URL so trailing slashes / casing don't create duplicates)
        var sourceMap: [Int: Int] = [:]
        let existing: [Source] = (try? await client.send("/api/sources")) ?? []
        let liveSources = state.sources.values.filter { !$0.deleted }
        for s in liveSources {
            progress("Adding \(s.name)…")
            let norm = normalizeLibraryURL(s.url)
            if let same = existing.first(where: { normalizeLibraryURL($0.url) == norm }) { sourceMap[s.id] = same.id; continue }
            struct Body: Encodable { let name, type, url, username, password, recentUrl, color: String }
            let pw = await LocalBackend.shared.secret(forSource: s.id)
            do {
                let created: Source = try await client.send("/api/sources", method: "POST", body: Body(name: s.name, type: s.type, url: s.url, username: s.username, password: pw, recentUrl: s.recentUrl, color: s.color))
                sourceMap[s.id] = created.id; report.libraries += 1
            } catch { report.problems.append("\(s.name): \(error.localizedDescription)") }
        }

        // If the user had local libraries and every single one failed to copy/match, stay in on-device mode.
        if !liveSources.isEmpty && sourceMap.isEmpty {
            report.switched = false
            return report
        }

        // Books, oldest activity first so the server's "reading" order comes out the same.
        struct Prog: Encodable { let locator: String; let percent: Double; let chapterIndex: Int; let chapterTitle: String; let chapterFraction: Double; let updatedAt: Double }
        struct Flag: Encodable { let at: Double }
        var bookMap: [String: String] = [:]
        let books = state.books.values.filter { !$0.deleted }.sorted { (state.progress[$0.id]?.updatedAt ?? $0.lastOpened) < (state.progress[$1.id]?.updatedAt ?? $1.lastOpened) }
        for (i, b) in books.enumerated() {
            guard let sid = sourceMap[b.sourceId] else { continue }
            progress("Copying books (\(i + 1) of \(books.count))…")
            var e = Entry(id: b.id, kind: "book", title: b.title)
            e.authors = b.authors.isEmpty ? [] : b.authors.components(separatedBy: ", ")
            e.series = b.series; e.seriesIndex = b.seriesIndex; e.summary = b.summary; e.cover = b.cover
            e.acquisitions = [Acquisition(href: b.acqHref, type: b.acqType, format: b.format)]
            e.absId = b.absId.isEmpty ? nil : b.absId
            struct Body: Encodable { let sourceId: Int; let entry: Entry }
            do {
                let nb: Book = try await client.send("/api/books", method: "POST", body: Body(sourceId: sid, entry: e))
                bookMap[b.id] = nb.id; report.books += 1
                if let p = state.progress[b.id], p.updatedAt > 0, p.updatedAt > nb.progress.updatedAt {
                    _ = try? await client.send("/api/books/\(nb.id)/progress", method: "PUT", body: Prog(locator: p.locator, percent: p.percent, chapterIndex: p.chapterIndex, chapterTitle: p.chapterTitle, chapterFraction: p.chapterFraction, updatedAt: p.updatedAt), as: OK.self)
                } else if b.lastOpened > 0 && nb.progress.updatedAt == 0 && (nb.lastOpened ?? 0) == 0 {
                    _ = try? await client.send("/api/books/\(nb.id)/progress", method: "PUT", body: Prog(locator: "", percent: 0, chapterIndex: 0, chapterTitle: "", chapterFraction: 0, updatedAt: b.lastOpened), as: OK.self)
                }
                if b.finishedAt > 0 && (nb.finishedAt ?? 0) == 0 { _ = try? await client.send("/api/books/\(nb.id)/finished", method: "POST", body: Flag(at: b.finishedAt), as: Book.self) }
                if b.archivedAt > 0 && nb.archived != true { _ = try? await client.send("/api/books/\(nb.id)/archive", method: "POST", body: Flag(at: b.archivedAt), as: Book.self) }
                // Share downloaded files and EPUB locations under the server's book id without deleting the local copy.
                APIClient.linkOrCopy(from: APIClient.localFile(id: b.id, format: b.format), to: APIClient.localFile(id: nb.id, format: b.format))
                APIClient.linkOrCopy(from: APIClient.locationsFile(id: b.id), to: APIClient.locationsFile(id: nb.id))
            } catch { report.problems.append("\(b.title): \(error.localizedDescription)") }
        }

        // Reading sessions (for stats and streaks)
        progress("Copying reading history…")
        struct Sess: Encodable { let id, bookId, day: String; let startedAt: Double; let seconds, pages: Int; let percentStart, percentEnd: Double; let mode: String }
        for s in state.sessions.values {
            guard let nb = bookMap[s.bookId] else { continue }
            if (try? await client.send("/api/sessions", method: "POST", body: Sess(id: s.id, bookId: nb, day: s.day, startedAt: s.startedAt, seconds: s.seconds, pages: s.pages, percentStart: s.percentStart, percentEnd: s.percentEnd, mode: s.mode), as: OK.self)) != nil {
                report.sessions += 1
            }
        }

        // Highlights and bookmarks
        progress("Copying highlights…")
        struct Ann: Encodable { let id, kind, locator, text, note, color, chapterTitle: String; let createdAt: Double }
        for a in state.annotations.values where !a.deleted {
            guard let nb = bookMap[a.bookId] else { continue }
            if (try? await client.send("/api/books/\(nb)/annotations", method: "POST", body: Ann(id: a.id, kind: a.kind, locator: a.locator, text: a.text, note: a.note, color: a.color, chapterTitle: a.chapterTitle, createdAt: a.createdAt), as: Annotation.self)) != nil {
                report.annotations += 1
            }
        }

        // Goals (only if changed on-device) and AI provider (only if the server has none yet).
        let mine: ServerSettings? = try? await LocalBackend.shared.handle(method: "GET", path: "/api/settings", body: nil).decoded()
        let theirs: ServerSettings? = try? await client.send("/api/settings")
        if let mine {
            var ai: AISettings?
            if theirs?.aiReady != true, mine.aiReady == true, var a = mine.ai {
                a.geminiKey = SecretStore.get(SecretStore.geminiKey); a.openaiKey = SecretStore.get(SecretStore.openaiKey)
                ai = a
            }
            if state.settings.updatedAt > 0 {
                struct Patch: Encodable { let dailyGoalMinutes: Int; let yearlyGoalBooks: Int; let recapMode: String; let recapMinBreakHours: Double; let ai: AISettings? }
                _ = try? await client.send("/api/settings", method: "PUT", body: Patch(dailyGoalMinutes: mine.dailyGoalMinutes, yearlyGoalBooks: mine.yearlyGoalBooks, recapMode: mine.recapMode, recapMinBreakHours: mine.recapMinBreakHours, ai: ai), as: ServerSettings.self)
            } else if let ai {
                struct AIPatch: Encodable { let ai: AISettings }
                _ = try? await client.send("/api/settings", method: "PUT", body: AIPatch(ai: ai), as: ServerSettings.self)
            }
        }

        use(client)
        await refresh(force: true)
        return report
    }

    /// Copies everything from the connected Folio server into on-device storage and switches to standalone mode.
    func moveToDevice(iCloud: Bool, progress: @escaping (String) -> Void) async throws -> MigrationReport {
        guard let api, !api.isLocal else { return MigrationReport(switched: false) }
        progress("Downloading your library from the server…")
        let export: ServerExport = try await api.send("/api/export")
        progress("Saving to this device…")
        UserDefaults.standard.set(iCloud ? "icloud" : "off", forKey: CloudSync.modeKey)
        let r = await LocalBackend.shared.importFromServer(export)
        UserDefaults.standard.set("local", forKey: "mode")
        self.api = APIClient(local: .shared)
        clear()
        await refresh(force: true)
        return MigrationReport(libraries: r.libraries, books: r.books, sessions: r.sessions, annotations: r.annotations, problems: r.problems, switched: true)
    }
}

extension Data {
    func decoded<T: Decodable>(_ type: T.Type = T.self) throws -> T { try JSONDecoder().decode(T.self, from: self) }
}
