import Foundation

/// Folio's server, running inside the app. In standalone mode `APIClient` sends every `/api/...` request
/// here instead of over the network, so the views work the same way in both modes. Libraries are fetched
/// directly from the phone; reading data lives in `LocalStore` and can sync through iCloud.
actor LocalBackend {
    static let shared = LocalBackend()

    let store: LocalStore
    let cacheDir: URL
    private struct Info { let root: ParsedFeed; let recentUrl: String; let searchTemplate: String; let at: Date }
    private var info: [Int: Info] = [:]
    private var recent: (at: Date, items: [Entry], errors: [RecentError])?
    var jobs: [String: RecapJob] = [:]
    let sync: CloudSync

    init(directory: URL? = nil, cacheDirectory: URL? = nil, sync: CloudSync? = nil) {
        store = LocalStore(directory: directory)
        cacheDir = cacheDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Local", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        self.sync = sync ?? CloudSync()
    }

    // MARK: - Entry points

    func handle(method: String, path: String, body: Data?) async throws -> Data {
        guard let comps = URLComponents(string: "folio-local://device" + (path.hasPrefix("/") ? path : "/" + path)) else { throw LocalError(400, "Bad request") }
        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.first == "api" else { throw LocalError(404, "Not found") }
        let route = Array(parts.dropFirst())
        let q = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let b: JSON = body.flatMap { try? jsonObject($0) as? JSON } ?? [:]
        let m = method.uppercased()

        var p: [String] = []
        func on(_ verb: String, _ pattern: String) -> Bool {
            guard verb == m else { return false }
            let segs = pattern.split(separator: "/").map(String.init)
            guard segs.count == route.count else { return false }
            var found: [String] = []
            for (a, r) in zip(segs, route) {
                if a.hasPrefix(":") { found.append(r.removingPercentEncoding ?? r) } else if a != r { return false }
            }
            p = found
            return true
        }

        if on("GET", "auth") { return try out(AuthInfo(required: false, ok: true)) }
        // Sources
        if on("GET", "sources") { await pullIfNeeded(); return try out(await sourcesList()) }
        if on("POST", "sources") { return try out(try saveSource(nil, b)) }
        if on("PUT", "sources/:id") { return try out(try saveSource(Int(p[0]), b)) }
        if on("DELETE", "sources/:id") { deleteSource(Int(p[0]) ?? 0); return try out(OK(ok: true)) }
        if on("POST", "sources/test") { return try out(try await testSource(b)) }
        if on("GET", "sources/:id/feed") { return try out(try await feed(Int(p[0]) ?? 0, url: q["url"], refresh: q["refresh"] == "1")) }
        // Discovery
        if on("GET", "recent") { return try out(try await recentAdded(limit: Int(q["limit"] ?? "") ?? 30, refresh: q["refresh"] == "1")) }
        if on("GET", "search") { return try out(await search(q["q"] ?? "")) }
        // Books
        if on("POST", "books") { return try out(try addBook(body: body)) }
        if on("GET", "books") { await pullIfNeeded(); return try out(listBooks(q["status"] ?? "reading")) }
        if on("GET", "books/:id") { await pullIfNeeded(); return try out(try await getBook(p[0])) }
        if on("DELETE", "books/:id/file") { removeFiles(p[0]); return try out(OK(ok: true)) }
        if on("DELETE", "books/:id") { removeFiles(p[0]); mutate { $0.books[p[0]]?.deleted = true; $0.books[p[0]]?.updatedAt = Clock.nowMs }; return try out(OK(ok: true)) }
        if on("PUT", "books/:id/progress") { try await saveProgress(p[0], b); return try out(OK(ok: true)) }
        if on("POST", "books/:id/finished") { return try out(try setFlag(p[0], \.finishedAt, on: (b["finished"] as? Bool) != false)) }
        if on("POST", "books/:id/archive") { return try out(try setFlag(p[0], \.archivedAt, on: (b["archived"] as? Bool) != false)) }
        if on("GET", "books/:id/pages") { return try out(try await comicPages(p[0])) }
        if on("GET", "books/:id/tracks") { return try out(try await tracks(p[0])) }
        // Annotations
        if on("GET", "books/:id/annotations") { return try out(annotations(p[0])) }
        if on("POST", "books/:id/annotations") { return try out(saveAnnotation(p[0], b)) }
        if on("DELETE", "annotations/:id") { mutate { $0.annotations[p[0]]?.deleted = true; $0.annotations[p[0]]?.updatedAt = Clock.nowMs }; return try out(OK(ok: true)) }
        // Sessions & stats
        if on("POST", "sessions") { try saveSession(b); return try out(OK(ok: true)) }
        if on("GET", "stats") { return try out(computeStats(today: q["today"])) }
        // AI
        if on("POST", "books/:id/recap") { return try out(JobRef(jobId: try await startRecap(p[0], b))) }
        if on("POST", "books/:id/characters") { return try out(JobRef(jobId: try await startCharacters(p[0], b))) }
        if on("GET", "recap/:job") { guard let j = jobs[p[0]] else { throw LocalError(404, "Recap job expired") }; return try out(j) }
        if on("GET", "define") { return try out(try await define(q["word"] ?? "", lang: q["lang"] ?? "en", context: q["context"] ?? "")) }
        // Settings
        if on("GET", "settings") { return try out(publicSettings()) }
        if on("PUT", "settings") { try saveSettings(b); return try out(publicSettings()) }

        throw LocalError(404, "This isn't available without a Folio server")
    }

    /// Binary resources: cover images and comic pages.
    func data(path: String) async throws -> Data {
        guard let comps = URLComponents(string: "folio-local://device" + path) else { throw LocalError(400, "Bad request") }
        let parts = comps.path.split(separator: "/").map(String.init)
        if comps.path == "/api/img" {
            let q = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            return try await image(sourceId: Int(q["s"] ?? "") ?? 0, url: q["u"] ?? "")
        }
        if parts.count == 5, parts[1] == "books", parts[3] == "pages" {
            let dir = pagesDir(parts[2]).standardizedFileURL
            let f = dir.appendingPathComponent(parts[4].removingPercentEncoding ?? parts[4]).standardizedFileURL
            guard f.deletingLastPathComponent() == dir, let d = try? Data(contentsOf: f) else { throw LocalError(404, "Page not found") }
            return d
        }
        throw LocalError(404, "Not found")
    }

    // MARK: - Helpers

    private func out<T: Encodable>(_ v: T) throws -> Data { try JSONEncoder().encode(v) }

    func mutate(_ f: (inout LState) -> Void) {
        store.mutate(f)
        schedulePush()
    }

    func ref(_ s: LSource) -> LibraryRef {
        LibraryRef(id: s.id, type: s.type, url: s.url, username: s.username, password: SecretStore.get(SecretStore.sourceKey(s.id)), recentUrl: s.recentUrl)
    }

    private func source(_ id: Int) throws -> LSource {
        guard let s = store.source(id) else { throw LocalError(404, "Library not found") }
        return s
    }

    private func publicSource(_ s: LSource, shortcuts: [Shortcut]? = nil, error: String? = nil) -> Source {
        Source(id: s.id, name: s.name, type: s.type, url: s.url, username: s.username, hasPassword: !SecretStore.get(SecretStore.sourceKey(s.id)).isEmpty,
               recentUrl: s.recentUrl, color: s.color, shortcuts: shortcuts, error: error)
    }

    private func infoFor(_ s: LSource, force: Bool = false) async throws -> Info {
        if let c = info[s.id], !force, Date().timeIntervalSince(c.at) < 30 * 60 { return c }
        let r = ref(s)
        let root = try await OPDS.fetchFeed(r, s.url)
        let i = Info(root: root, recentUrl: OPDS.recentUrl(r, root: root), searchTemplate: s.type == "audiobookshelf" ? "" : await OPDS.searchTemplate(r, root: root), at: Date())
        info[s.id] = i
        return i
    }

    private func imgUrl(_ sid: Int, _ u: String?) -> String {
        guard let u, !u.isEmpty else { return "" }
        return "/api/img?s=\(sid)&u=\(queryEncode(u))"
    }

    private func decorate(_ sid: Int, _ entries: [Entry]) -> [Entry] {
        entries.map { e0 in
            var e = e0
            e.sourceId = sid
            if let best = OPDS.best(e.acquisitions ?? []) {
                let id = OPDS.bookId(sid, best.href)
                e.bookId = id
                let k = store.book(id)
                e.percent = k.flatMap { _ in store.state.progress[id]?.percent }
                e.finished = (k?.finishedAt ?? 0) > 0
                e.opened = (k?.lastOpened ?? 0) > 0
            }
            e.coverUrl = imgUrl(sid, e.cover)
            e.thumbUrl = imgUrl(sid, e.thumb)
            return e
        }
    }

    // MARK: - Sources

    private func sourcesList() async -> [Source] {
        var outList: [Source] = []
        await withTaskGroup(of: (Int, Source).self) { g in
            for (i, s) in store.liveSources.enumerated() {
                g.addTask {
                    do {
                        let inf = try await self.infoFor(s)
                        let sc = inf.root.entries.filter { $0.kind == "nav" }.prefix(12).map { Shortcut(title: $0.title, href: $0.href ?? "") }
                        return (i, await self.publicSource(s, shortcuts: Array(sc)))
                    } catch { return (i, await self.publicSource(s, shortcuts: [], error: error.localizedDescription)) }
                }
            }
            var tmp: [(Int, Source)] = []
            for await r in g { tmp.append(r) }
            outList = tmp.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return outList
    }

    private func saveSource(_ id: Int?, _ b: JSON) throws -> Source {
        let existing = id.flatMap { store.source($0) }
        if id != nil && existing == nil { throw LocalError(404, "Library not found") }
        let url = (b["url"] as? String ?? existing?.url ?? "").trimmed
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), (scheme == "http" || scheme == "https"), u.host != nil else { throw LocalError(400, "Enter a full OPDS URL, e.g. https://books.example.com/opds") }
        let sid = existing?.id ?? Int.random(in: 1...Int(Int32.max))
        var s = existing ?? LSource(id: sid, name: "", type: "generic", url: url, updatedAt: 0)
        s.name = (b["name"] as? String ?? s.name).trimmed.nilIfEmpty ?? "Library"
        s.type = b["type"] as? String ?? s.type
        s.url = url
        s.username = b["username"] as? String ?? s.username
        s.recentUrl = b["recentUrl"] as? String ?? s.recentUrl
        s.color = b["color"] as? String ?? s.color
        s.updatedAt = Clock.nowMs
        s.deleted = false
        if let pw = b["password"] as? String, pw != "••••••" { SecretStore.set(SecretStore.sourceKey(sid), pw) }
        let final = s
        mutate { $0.sources[String(sid)] = final }
        info[sid] = nil; recent = nil
        return publicSource(final)
    }

    private func deleteSource(_ id: Int) {
        mutate { $0.sources[String(id)]?.deleted = true; $0.sources[String(id)]?.updatedAt = Clock.nowMs }
        SecretStore.set(SecretStore.sourceKey(id), "")
        info[id] = nil; recent = nil
    }

    private func testSource(_ b: JSON) async throws -> JSON {
        let existingId = b.has("id") ? Int(b.num("id")) : nil
        let rawPw = b.str("password")
        let pw = (rawPw == "••••••" && existingId != nil) ? SecretStore.get(SecretStore.sourceKey(existingId!)) : rawPw
        let r = LibraryRef(id: existingId ?? 0, type: b.str("type").nilIfEmpty ?? "generic", url: b.str("url").trimmed, username: b.str("username"), password: pw)
        let root = try await OPDS.fetchFeed(r, r.url)
        return ["ok": true, "title": root.title, "entries": root.entries.count, "recentUrl": OPDS.recentUrl(r, root: root), "search": !(await OPDS.searchTemplate(r, root: root)).isEmpty]
    }
    private func out(_ j: JSON) throws -> Data { jsonData(j) }

    private func feed(_ sid: Int, url: String?, refresh: Bool) async throws -> Feed {
        let s = try source(sid)
        let u = url?.nilIfEmpty ?? s.url
        let f: ParsedFeed
        if u == s.url { f = try await infoFor(s, force: refresh).root } else { f = try await OPDS.fetchFeed(ref(s), u) }
        return Feed(title: f.title, entries: decorate(sid, f.entries), groups: f.groups.map { FeedGroup(title: $0.title, href: $0.href, entries: decorate(sid, $0.entries)) }, links: f.links, url: u)
    }

    // MARK: - Recently added & search

    private func recentFor(_ s: LSource, limit: Int) async throws -> [Entry] {
        let inf = try await infoFor(s)
        let r = ref(s)
        var entries: [Entry]
        if s.type == "audiobookshelf" {
            var all: [Entry] = []
            for nav in inf.root.entries where nav.kind == "nav" {
                if let f = try? await OPDS.fetchFeed(r, nav.href ?? "") { all += f.entries }
            }
            entries = Array(all.sorted { parseDateMs($0.updated) > parseDateMs($1.updated) }.prefix(limit))
        } else {
            if inf.recentUrl.isEmpty { return [] }
            var f = try await OPDS.fetchFeed(r, inf.recentUrl)
            entries = f.entries
            var pages = 0
            while entries.count < limit, !f.next.isEmpty, pages < 5 { f = try await OPDS.fetchFeed(r, f.next); entries += f.entries; pages += 1 }
            entries = Array(entries.prefix(limit))
        }
        return decorate(s.id, entries).map { var e = $0; e.sourceName = s.name; return e }
    }

    private func recentAdded(limit: Int, refresh: Bool) async throws -> RecentResponse {
        let limit = min(max(limit, 1), 100)
        if recent == nil || refresh || Date().timeIntervalSince(recent!.at) > 600 {
            let sources = store.liveSources
            var results: [(Int, [Entry]?, String?)] = []
            await withTaskGroup(of: (Int, [Entry]?, String?).self) { g in
                for (i, s) in sources.enumerated() {
                    g.addTask { do { return (i, try await self.recentFor(s, limit: limit), nil) } catch { return (i, nil, error.localizedDescription) } }
                }
                for await r in g { results.append(r) }
            }
            results.sort { $0.0 < $1.0 }
            // Newest first when dates exist; otherwise keep each feed's own order, interleaved.
            var ranked: [(e: Entry, rank: Int, t: Double)] = []
            for r in results { for (k, e) in (r.1 ?? []).enumerated() { ranked.append((e, k, parseDateMs(e.updated))) } }
            ranked.sort { $0.t != $1.t ? $0.t > $1.t : $0.rank < $1.rank }
            recent = (Date(), ranked.map(\.e), results.compactMap { r in r.2.map { RecentError(source: sources[r.0].name, error: $0) } })
        }
        let items = recent!.items.prefix(limit).map { e0 -> Entry in
            var e = e0
            if let id = e.bookId { let k = store.book(id); e.percent = k.flatMap { _ in store.state.progress[id]?.percent }; e.opened = (k?.lastOpened ?? 0) > 0; e.finished = (k?.finishedAt ?? 0) > 0 }
            return e
        }
        return RecentResponse(items: Array(items), errors: recent!.errors)
    }

    private func search(_ q: String) async -> SearchResponse {
        let q = q.trimmed
        if q.isEmpty { return SearchResponse(results: []) }
        var results: [(Int, SearchResult)] = []
        await withTaskGroup(of: (Int, SearchResult).self) { g in
            for (i, s) in store.liveSources.enumerated() {
                g.addTask {
                    let src = await self.publicSource(s)
                    do {
                        if s.type == "audiobookshelf" { return (i, SearchResult(source: src, entries: await self.decorate(s.id, try await ABS.search(self.ref(s), q)), error: nil)) }
                        let inf = try await self.infoFor(s)
                        if inf.searchTemplate.isEmpty { return (i, SearchResult(source: src, entries: [], error: "Search not supported by this library")) }
                        let url = inf.searchTemplate.replacingOccurrences(of: "{searchTerms}", with: queryEncode(q)).reReplace("\\{[^}]+\\?\\}", "")
                        let f = try await OPDS.fetchFeed(self.ref(s), url)
                        return (i, SearchResult(source: src, entries: await self.decorate(s.id, f.entries), error: nil))
                    } catch { return (i, SearchResult(source: src, entries: [], error: error.localizedDescription)) }
                }
            }
            for await r in g { results.append(r) }
        }
        return SearchResponse(results: results.sorted { $0.0 < $1.0 }.map(\.1))
    }

    // MARK: - Images

    private func image(sourceId: Int, url: String) async throws -> Data {
        let dir = cacheDir.appendingPathComponent("img", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(sha1Hex("\(sourceId)|\(url)"))
        if let d = try? Data(contentsOf: file) { return d }
        let s = try source(sourceId)
        let (data, res) = try await OPDS.fetch(ref(s), url, headers: ["Accept": "image/*"])
        let type = res.value(forHTTPHeaderField: "Content-Type") ?? "image/jpeg"
        guard type.hasPrefix("image/") else { throw LocalError(415, "Not an image") }
        try? data.write(to: file, options: .atomic)
        return data
    }

    // MARK: - Books

    func publicBook(_ b: LBook) -> Book {
        let p = store.state.progress[b.id] ?? LProgress()
        let st = store.state.settings
        let hoursAway = p.updatedAt > 0 ? (Clock.nowMs - p.updatedAt) / 3_600_000 : 0
        let recapOffer = st.recapMode != "off" && aiConfigured() && ["epub", "pdf"].contains(b.format)
            && p.percent * 100 >= st.recapMinPercent && hoursAway >= st.recapMinBreakHours && b.finishedAt == 0
        let downloaded = FileManager.default.fileExists(atPath: APIClient.localFile(id: b.id, format: b.format).path)
        return Book(id: b.id, sourceId: b.sourceId, title: b.title, authors: b.authors, series: b.series.nilIfEmpty, summary: b.summary, format: b.format,
                    coverUrl: imgUrl(b.sourceId, b.cover), downloaded: downloaded,
                    progress: Progress(locator: p.locator, percent: p.percent, chapterIndex: p.chapterIndex, chapterTitle: p.chapterTitle, chapterFraction: p.chapterFraction, updatedAt: p.updatedAt),
                    recapOffer: recapOffer, recapMode: st.recapMode, finishedAt: b.finishedAt, lastOpened: b.lastOpened, archived: b.archivedAt > 0,
                    source: b.absId.isEmpty ? "opds" : "audiobookshelf")
    }

    private func book(_ id: String) throws -> LBook {
        guard let b = store.book(id) else { throw LocalError(404, "Book not found") }
        return b
    }

    private func addBook(body: Data?) throws -> Book {
        struct Body: Decodable { let sourceId: Int; let entry: Entry }
        guard let body, let req = try? JSONDecoder().decode(Body.self, from: body) else { throw LocalError(400, "Missing book") }
        let s = try source(req.sourceId)
        guard let best = OPDS.best(req.entry.acquisitions ?? []) else {
            throw LocalError(422, "No readable format (EPUB, PDF, comic or audio) is offered for this book. Convert it in Calibre first.")
        }
        let id = OPDS.bookId(s.id, best.href)
        let e = req.entry
        let now = Clock.nowMs
        mutate { st in
            var b = st.books[id] ?? LBook(id: id, sourceId: s.id, title: "", acqHref: best.href, format: best.format ?? "", addedAt: now, updatedAt: now)
            b.title = e.title.nilIfEmpty ?? "Untitled"
            b.authors = (e.authors ?? []).joined(separator: ", ")
            b.series = e.series ?? ""
            b.seriesIndex = e.seriesIndex ?? ""
            b.summary = e.summary ?? ""
            b.cover = e.cover?.nilIfEmpty ?? e.thumb ?? ""
            b.acqHref = best.href
            b.acqType = best.type ?? ""
            if b.format.isEmpty || st.books[id] == nil { b.format = best.format ?? "" }
            if let a = e.absId, !a.isEmpty { b.absId = a }
            b.deleted = false
            b.updatedAt = now
            st.books[id] = b
        }
        return publicBook(try book(id))
    }

    private func listBooks(_ status: String) -> [Book] {
        let all = store.state.books.values.filter { !$0.deleted }
        let filtered: [LBook]
        switch status {
        case "archived": filtered = all.filter { $0.archivedAt > 0 }
        case "finished": filtered = all.filter { $0.finishedAt > 0 && $0.archivedAt == 0 }
        case "all": filtered = all.filter { $0.lastOpened > 0 && $0.archivedAt == 0 }
        default: filtered = all.filter { $0.lastOpened > 0 && $0.finishedAt == 0 && $0.archivedAt == 0 }
        }
        let key = { (b: LBook) in self.store.state.progress[b.id]?.updatedAt ?? b.lastOpened }
        return filtered.sorted { key($0) > key($1) }.prefix(100).map(publicBook)
    }

    private func getBook(_ id: String) async throws -> Book {
        let b = try book(id)
        if !b.absId.isEmpty, let s = store.source(b.sourceId), let p = await ABS.getProgress(ref(s), b.absId) {
            // Two-way sync: adopt newer progress from Audiobookshelf's own apps.
            let last = p.num("lastUpdate"), mine = store.state.progress[id]?.updatedAt ?? 0
            if last > mine {
                let audio = b.format == "audio"
                let cur = store.state.progress[id] ?? LProgress()
                mutate { st in
                    var np = cur
                    np.locator = audio ? String(p.num("currentTime")) : (p.str("ebookLocation").nilIfEmpty ?? cur.locator)
                    np.percent = audio ? p.num("progress") : (p.has("ebookProgress") ? p.num("ebookProgress") : cur.percent)
                    np.updatedAt = last
                    st.progress[id] = np
                    if (p["isFinished"] as? Bool) == true, (st.books[id]?.finishedAt ?? 0) == 0 {
                        st.books[id]?.finishedAt = p.num("finishedAt") > 0 ? p.num("finishedAt") : Clock.nowMs
                        st.books[id]?.updatedAt = Clock.nowMs
                    }
                }
            }
        }
        return publicBook(try book(id))
    }

    private func saveProgress(_ id: String, _ p: JSON) async throws {
        let b = try book(id)
        let percent = min(1, max(0, p.num("percent")))
        let now = Clock.nowMs
        mutate { st in
            st.progress[id] = LProgress(locator: p.str("locator"), percent: percent, chapterIndex: Int(p.num("chapterIndex")), chapterTitle: p.str("chapterTitle"), chapterFraction: p.num("chapterFraction"), updatedAt: now)
            st.books[id]?.lastOpened = now
            if percent >= 0.995, (st.books[id]?.finishedAt ?? 0) == 0 { st.books[id]?.finishedAt = now }
            st.books[id]?.updatedAt = now
        }
        if !b.absId.isEmpty, let s = store.source(b.sourceId) {
            let body: JSON = b.format == "audio"
                ? ["currentTime": Double(p.str("locator")) ?? 0, "duration": p.num("duration"), "progress": percent, "isFinished": percent >= 0.995]
                : ["ebookLocation": p.str("locator"), "ebookProgress": percent, "isFinished": percent >= 0.995]
            let r = ref(s), absId = b.absId
            Task { try? await ABS.setProgress(r, absId, body) }
        }
    }

    private func setFlag(_ id: String, _ kp: WritableKeyPath<LBook, Double>, on: Bool) throws -> Book {
        _ = try book(id)
        mutate { st in st.books[id]?[keyPath: kp] = on ? Clock.nowMs : 0; st.books[id]?.updatedAt = Clock.nowMs }
        return publicBook(try book(id))
    }

    private func removeFiles(_ id: String) {
        if let b = store.book(id) { try? FileManager.default.removeItem(at: APIClient.localFile(id: id, format: b.format)) }
        try? FileManager.default.removeItem(at: pagesDir(id))
    }

    /// Downloads a book file straight from its library.
    func download(bookId: String, to dest: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let b = try book(bookId)
        if !b.absId.isEmpty && b.format == "audio" { throw LocalError(400, "Audiobookshelf audio is streamed by track, not downloaded") }
        let s = try source(b.sourceId)
        let req = try OPDS.request(ref(s), b.acqHref, headers: ["Accept": "*/*"], timeout: 600)
        let tmp = try await DownloadTask(request: req, progress: progress).run()
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        mutate { $0.books[bookId]?.lastOpened = Clock.nowMs; $0.books[bookId]?.updatedAt = Clock.nowMs }
    }

    func ensureFile(_ id: String) async throws -> URL {
        let b = try book(id)
        let dest = APIClient.localFile(id: id, format: b.format)
        if FileManager.default.fileExists(atPath: dest.path) { return dest }
        try await download(bookId: id, to: dest) { _ in }
        return dest
    }

    // MARK: - Comics & audio

    func pagesDir(_ id: String) -> URL { cacheDir.appendingPathComponent("pages", isDirectory: true).appendingPathComponent(id, isDirectory: true) }

    private func comicPages(_ id: String) async throws -> PagesResponse {
        let b = try book(id)
        guard ["cbz", "cbr"].contains(b.format) else { throw LocalError(422, "Not a comic") }
        if b.format == "cbr" { throw LocalError(422, "CBR comics can't be opened on the device yet. Convert them to CBZ, or connect a Folio server.") }
        let dir = pagesDir(id)
        let fm = FileManager.default
        var files = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted(by: naturalLess)
        if files.isEmpty {
            let file = try await ensureFile(id)
            files = try await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                let zip = try ZipReader(url: file)
                let images = zip.entries.filter { e in
                    !e.isDirectory && !e.name.contains("__MACOSX") && !(e.name.split(separator: "/").last ?? "").hasPrefix(".")
                        && e.name.lowercased().reTest("\\.(jpe?g|png|gif|webp|avif|bmp)$")
                }.sorted { naturalLess($0.name, $1.name) }
                let tmpDir = dir.deletingLastPathComponent().appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
                try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                do {
                    for (i, e) in images.enumerated() {
                        let ext = (e.name as NSString).pathExtension.lowercased()
                        try zip.read(e).write(to: tmpDir.appendingPathComponent(String(format: "%04d.%@", i + 1, ext)))
                    }
                    try? fm.removeItem(at: dir)
                    try fm.moveItem(at: tmpDir, to: dir)
                } catch {
                    try? fm.removeItem(at: tmpDir)
                    throw error
                }
                return ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted(by: naturalLess)
            }.value
        }
        mutate { $0.books[id]?.lastOpened = Clock.nowMs; $0.books[id]?.updatedAt = Clock.nowMs }
        return PagesResponse(count: files.count, pages: files.enumerated().map { ComicPage(index: $0.offset, name: $0.element, url: "/api/books/\(id)/pages/\($0.element)") })
    }

    private func tracks(_ id: String) async throws -> TracksResponse {
        let b = try book(id)
        guard b.format == "audio" else { throw LocalError(422, "Not an audiobook") }
        if b.absId.isEmpty { return TracksResponse(tracks: [Track(index: 0, duration: 0, startOffset: 0, url: "")]) }
        let s = try source(b.sourceId)
        let r = ref(s)
        // Streamed straight from Audiobookshelf; its API accepts the token as a query parameter.
        return TracksResponse(tracks: try await ABS.tracks(r, b.absId).map {
            let sep = $0.contentUrl.contains("?") ? "&" : "?"
            return Track(index: $0.index, duration: $0.duration, startOffset: $0.startOffset, url: ABS.base(r) + $0.contentUrl + sep + "token=" + queryEncode(r.password))
        })
    }

    // MARK: - Annotations & sessions

    private func publicAnnotation(_ a: LAnnotation) -> Annotation {
        Annotation(id: a.id, kind: a.kind, locator: a.locator, text: a.text, note: a.note, color: a.color, chapter_title: a.chapterTitle, created_at: a.createdAt)
    }

    private func annotations(_ bookId: String) -> [Annotation] {
        store.state.annotations.values.filter { $0.bookId == bookId && !$0.deleted }.sorted { $0.createdAt < $1.createdAt }.map(publicAnnotation)
    }

    private func saveAnnotation(_ bookId: String, _ a: JSON) -> Annotation {
        let id = a.str("id").nilIfEmpty ?? UUID().uuidString.lowercased()
        let now = Clock.nowMs
        var rec = store.state.annotations[id] ?? LAnnotation(id: id, bookId: bookId, kind: a.str("kind") == "bookmark" ? "bookmark" : "highlight", locator: a.str("locator"), text: a.str("text"),
                                                              note: "", color: "yellow", chapterTitle: a.str("chapterTitle"), createdAt: a.num("createdAt") > 0 ? a.num("createdAt") : now, updatedAt: now)
        rec.note = a.str("note")
        rec.color = a.str("color").nilIfEmpty ?? "yellow"
        rec.updatedAt = now
        rec.deleted = false
        let final = rec
        mutate { $0.annotations[id] = final }
        return publicAnnotation(final)
    }

    private func saveSession(_ s: JSON) throws {
        let id = s.str("id"), bookId = s.str("bookId"), day = s.str("day")
        guard !id.isEmpty, !bookId.isEmpty, day.reTest("^\\d{4}-\\d{2}-\\d{2}$") else { throw LocalError(400, "id, bookId and day are required") }
        let rec = LSession(id: id, bookId: bookId, day: day, startedAt: s.num("startedAt") > 0 ? s.num("startedAt") : Clock.nowMs,
                           seconds: min(max(0, Int(s.num("seconds").rounded())), 6 * 3600), pages: Int(s.num("pages")),
                           percentStart: s.num("percentStart"), percentEnd: s.num("percentEnd"), mode: s.str("mode") == "listen" ? "listen" : "read", updatedAt: Clock.nowMs)
        mutate { $0.sessions[id] = rec }
    }

    // MARK: - Settings

    private func publicSettings() -> ServerSettings {
        let s = store.state.settings
        let ai = AISettings(provider: s.ai.provider, geminiKey: SecretStore.get(SecretStore.geminiKey).isEmpty ? "" : "••••••", geminiModel: s.ai.geminiModel,
                            ollamaUrl: s.ai.ollamaUrl, ollamaModel: s.ai.ollamaModel, openaiBase: s.ai.openaiBase,
                            openaiKey: SecretStore.get(SecretStore.openaiKey).isEmpty ? "" : "••••••", openaiModel: s.ai.openaiModel)
        return ServerSettings(dailyGoalMinutes: s.dailyGoalMinutes, yearlyGoalBooks: s.yearlyGoalBooks, recapMode: s.recapMode, recapMinBreakHours: s.recapMinBreakHours,
                              aiReady: aiConfigured(), recapMinPercent: s.recapMinPercent, ai: ai)
    }

    private func saveSettings(_ b: JSON) throws {
        var s = store.state.settings
        if b.has("dailyGoalMinutes") { s.dailyGoalMinutes = Int(b.num("dailyGoalMinutes")) }
        if b.has("yearlyGoalBooks") { s.yearlyGoalBooks = Int(b.num("yearlyGoalBooks")) }
        if b.has("recapMinBreakHours") { s.recapMinBreakHours = b.num("recapMinBreakHours") }
        if b.has("recapMinPercent") { s.recapMinPercent = b.num("recapMinPercent") }
        if ["ask", "auto", "off"].contains(b.str("recapMode")) { s.recapMode = b.str("recapMode") }
        if let ai = b["ai"] as? JSON {
            if let v = ai["provider"] as? String { s.ai.provider = v.trimmed }
            if let v = ai["geminiModel"] as? String { s.ai.geminiModel = v.trimmed }
            if let v = ai["ollamaUrl"] as? String { s.ai.ollamaUrl = v.trimmed }
            if let v = ai["ollamaModel"] as? String { s.ai.ollamaModel = v.trimmed }
            if let v = ai["openaiBase"] as? String { s.ai.openaiBase = v.trimmed }
            if let v = ai["openaiModel"] as? String { s.ai.openaiModel = v.trimmed }
            if let v = ai["geminiKey"] as? String, v != "••••••" { SecretStore.set(SecretStore.geminiKey, v.trimmed) }
            if let v = ai["openaiKey"] as? String, v != "••••••" { SecretStore.set(SecretStore.openaiKey, v.trimmed) }
        }
        s.updatedAt = Clock.nowMs
        let final = s
        mutate { $0.settings = final }
    }

    // MARK: - iCloud sync

    private var lastPull = Date.distantPast
    private var hasPushedOnce = false
    private var pullTask: Task<Void, Never>?
    private var pushTask: Task<Void, Never>?

    /// Merge other devices' copies, at most every 20 seconds unless forced.
    func pullIfNeeded(force: Bool = false) async {
        guard sync.enabled else { return }
        if let existing = pullTask {
            await existing.value
            if !force { return }
        }
        guard force || Date().timeIntervalSince(lastPull) > 20 else { return }
        let t = Task {
            let others = await self.sync.readOthers()
            if let snapshot = self.finishPull(others, forceWrite: force) {
                await self.sync.write(snapshot)
            }
        }
        pullTask = t
        await t.value
        if pullTask == t { pullTask = nil }
    }

    private func finishPull(_ others: [LState], forceWrite: Bool) -> LState? {
        lastPull = Date()
        var merged = store.state
        var changed = false
        for o in others { if merged.merge(o) { changed = true } }
        if changed { store.replace(merged); recent = nil }
        if changed || forceWrite || !hasPushedOnce {
            hasPushedOnce = true
            return store.state
        }
        return nil
    }

    private func schedulePush() {
        guard sync.enabled else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            await self.push()
        }
    }
    private func push() async { hasPushedOnce = true; await sync.write(store.state) }

    /// Everything stored on the device, for moving to a Folio server.
    func snapshot() -> LState { store.state }
    func secret(forSource id: Int) -> String { SecretStore.get(SecretStore.sourceKey(id)) }
    func localSummary() -> (libraries: Int, books: Int) {
        (store.liveSources.count, store.state.books.values.filter { !$0.deleted }.count)
    }

    /// Merges a full export from a Folio server into on-device storage, preserving newer local records.
    func importFromServer(_ export: ServerExport) async -> (libraries: Int, books: Int, sessions: Int, annotations: Int, problems: [String]) {
        await pullIfNeeded(force: true)
        var libCount = 0, bookCount = 0, sessionCount = 0, annCount = 0
        let problems: [String] = []
        let now = Clock.nowMs

        var sourceMap: [Int: Int] = [:]
        var bookMap: [String: String] = [:]

        store.mutate { st in
            // 1. Sources (match existing by normalized URL)
            for src in export.sources {
                let norm = normalizeLibraryURL(src.url)
                if let existing = st.sources.values.first(where: { !$0.deleted && normalizeLibraryURL($0.url) == norm }) {
                    sourceMap[src.id] = existing.id
                    if let pw = src.password, !pw.isEmpty, SecretStore.get(SecretStore.sourceKey(existing.id)).isEmpty {
                        SecretStore.set(SecretStore.sourceKey(existing.id), pw)
                    }
                    continue
                }
                let localId = Int.random(in: 1...Int(Int32.max))
                let rec = LSource(id: localId, name: src.name.trimmed.nilIfEmpty ?? "Library", type: src.type, url: src.url.trimmed,
                                  username: src.username ?? "", recentUrl: src.recentUrl ?? "", color: src.color ?? "", sort: src.sort ?? 0,
                                  updatedAt: now, deleted: false)
                st.sources[String(localId)] = rec
                if let pw = src.password, !pw.isEmpty { SecretStore.set(SecretStore.sourceKey(localId), pw) }
                sourceMap[src.id] = localId
                libCount += 1
            }

            // 2. Books & progress
            for b in export.books {
                guard let sid = b.sourceId.flatMap({ sourceMap[$0] }) else { continue }
                let localId = OPDS.bookId(sid, b.acqHref)
                bookMap[b.id] = localId
                let fmt = (b.format ?? "").nilIfEmpty ?? OPDS.formatOf(b.acqType, b.acqHref)
                let cur = st.books[localId]
                var rec = cur ?? LBook(id: localId, sourceId: sid, title: b.title, acqHref: b.acqHref, format: fmt, addedAt: b.addedAt ?? now, updatedAt: now)
                rec.sourceId = sid
                rec.title = b.title.nilIfEmpty ?? rec.title
                rec.authors = b.authors ?? rec.authors
                rec.series = b.series ?? rec.series
                rec.seriesIndex = b.seriesIndex ?? rec.seriesIndex
                rec.summary = b.summary ?? rec.summary
                rec.cover = b.cover ?? rec.cover
                rec.acqHref = b.acqHref
                rec.acqType = b.acqType ?? rec.acqType
                if !fmt.isEmpty { rec.format = fmt }
                if let absId = b.absId, !absId.isEmpty { rec.absId = absId }
                rec.lastOpened = max(rec.lastOpened, b.lastOpened ?? 0)
                rec.finishedAt = max(rec.finishedAt, b.finishedAt ?? 0)
                rec.archivedAt = max(rec.archivedAt, b.archivedAt ?? 0)
                rec.deleted = false
                rec.updatedAt = now
                st.books[localId] = rec
                bookCount += 1

                let pAt = b.progressAt ?? 0
                if pAt > (st.progress[localId]?.updatedAt ?? 0) {
                    st.progress[localId] = LProgress(locator: b.locator ?? "", percent: min(1, max(0, b.percent ?? 0)),
                                                     chapterIndex: b.chapterIndex ?? 0, chapterTitle: b.chapterTitle ?? "",
                                                     chapterFraction: b.chapterFraction ?? 0, updatedAt: pAt)
                }

                // Keep downloaded book files & EPUB location caches under the local book id (zero extra space via hard link).
                if !fmt.isEmpty {
                    APIClient.linkOrCopy(from: APIClient.localFile(id: b.id, format: fmt), to: APIClient.localFile(id: localId, format: fmt))
                }
                APIClient.linkOrCopy(from: APIClient.locationsFile(id: b.id), to: APIClient.locationsFile(id: localId))
            }

            // 3. Reading sessions
            for s in export.sessions {
                guard let localBookId = bookMap[s.bookId], s.day.reTest("^\\d{4}-\\d{2}-\\d{2}$") else { continue }
                let existingSecs = st.sessions[s.id]?.seconds ?? -1
                let secs = min(max(0, s.seconds ?? 0), 6 * 3600)
                if secs > existingSecs {
                    st.sessions[s.id] = LSession(id: s.id, bookId: localBookId, day: s.day, startedAt: s.startedAt ?? now,
                                                 seconds: secs, pages: s.pages ?? 0, percentStart: s.percentStart ?? 0,
                                                 percentEnd: s.percentEnd ?? 0, mode: s.mode == "listen" ? "listen" : "read", updatedAt: now)
                    sessionCount += 1
                }
            }

            // 4. Highlights & bookmarks
            for a in export.annotations {
                guard let localBookId = bookMap[a.bookId] else { continue }
                if let existing = st.annotations[a.id], existing.deleted, existing.updatedAt > (a.createdAt ?? 0) { continue }
                st.annotations[a.id] = LAnnotation(id: a.id, bookId: localBookId, kind: a.kind == "bookmark" ? "bookmark" : "highlight",
                                                   locator: a.locator, text: a.text ?? "", note: a.note ?? "",
                                                   color: a.color?.nilIfEmpty ?? "yellow", chapterTitle: a.chapterTitle ?? "",
                                                   createdAt: a.createdAt ?? now, updatedAt: now, deleted: false)
                annCount += 1
            }

            // 5. Goals & AI config
            if let srv = export.settings {
                st.settings.dailyGoalMinutes = srv.dailyGoalMinutes
                st.settings.yearlyGoalBooks = srv.yearlyGoalBooks
                st.settings.recapMode = srv.recapMode
                st.settings.recapMinBreakHours = srv.recapMinBreakHours
                if let minPct = srv.recapMinPercent { st.settings.recapMinPercent = minPct }
                if let ai = srv.ai, !ai.provider.isEmpty, st.settings.ai.provider.isEmpty {
                    st.settings.ai = LAIConfig(provider: ai.provider, geminiModel: ai.geminiModel, ollamaUrl: ai.ollamaUrl,
                                               ollamaModel: ai.ollamaModel, openaiBase: ai.openaiBase, openaiModel: ai.openaiModel)
                    if !ai.geminiKey.isEmpty && ai.geminiKey != "••••••" { SecretStore.set(SecretStore.geminiKey, ai.geminiKey) }
                    if !ai.openaiKey.isEmpty && ai.openaiKey != "••••••" { SecretStore.set(SecretStore.openaiKey, ai.openaiKey) }
                }
                st.settings.updatedAt = now
            }
        }

        info = [:]; recent = nil
        if sync.enabled { await push() }
        return (libCount, bookCount, sessionCount, annCount, problems)
    }
}
