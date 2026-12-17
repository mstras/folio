import Foundation

/// A library with its secret, ready to make requests.
struct LibraryRef: Sendable {
    let id: Int
    let type: String
    let url: String
    let username: String
    let password: String
    var recentUrl: String = ""
}

/// A parsed feed, with the extra links the backend needs beyond what the app's `Feed` model carries.
struct ParsedFeed {
    var title = ""
    var entries: [Entry] = []
    var groups: [FeedGroup] = []
    var next = "", prev = "", start = "", search = "", searchType = "", newest = ""
    var links: FeedLinks { FeedLinks(next: next.nilIfEmpty, prev: prev.nilIfEmpty, start: start.nilIfEmpty, search: search.nilIfEmpty) }
}

enum OPDS {
    static let userAgent = "Folio/1.0 (+OPDS reader)"

    // MARK: Requests

    static func headers(_ s: LibraryRef) -> [String: String] {
        var h = ["User-Agent": userAgent, "Accept": "application/atom+xml, application/opds+json, application/xml;q=0.9, */*;q=0.8"]
        if s.type == "audiobookshelf" { h["Authorization"] = "Bearer \(s.password)"; h["Accept"] = "application/json, */*"; return h }
        if !s.username.isEmpty { h["Authorization"] = "Basic " + Data("\(s.username):\(s.password)".utf8).base64EncodedString() }
        else if !s.password.isEmpty && s.type == "komga" { h["X-API-Key"] = s.password }
        return h
    }

    /// Credentials are only sent to the library's own host (covers on a CDN get a plain request).
    static func request(_ s: LibraryRef, _ url: String, method: String = "GET", body: Data? = nil, headers extra: [String: String] = [:], timeout: TimeInterval = 20) throws -> URLRequest {
        guard let u = URL(string: url), u.scheme?.hasPrefix("http") == true else { throw LocalError(400, "That address doesn't look right: \(url)") }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpMethod = method
        r.httpBody = body
        let sameHost = URL(string: s.url)?.host?.lowercased() == u.host?.lowercased()
        for (k, v) in headers(s) where sameHost || k == "User-Agent" || k == "Accept" { r.setValue(v, forHTTPHeaderField: k) }
        for (k, v) in extra { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    static func fetch(_ s: LibraryRef, _ url: String, method: String = "GET", body: Data? = nil, headers: [String: String] = [:], timeout: TimeInterval = 20) async throws -> (Data, HTTPURLResponse) {
        let req = try request(s, url, method: method, body: body, headers: headers, timeout: timeout)
        let data: Data, res: URLResponse
        do { (data, res) = try await URLSession.shared.data(for: req) }
        catch let e as URLError where e.code == .timedOut { throw LocalError(504, "The library took too long to respond") }
        catch let e as URLError { throw LocalError(502, "Couldn't reach \(req.url?.host ?? "the library"): \(e.localizedDescription)") }
        let http = res as? HTTPURLResponse ?? HTTPURLResponse()
        guard (200..<300).contains(http.statusCode) else {
            let host = req.url?.host ?? ""
            throw LocalError(502, http.statusCode == 401 || http.statusCode == 403 ? "\(host) rejected the library's username, password or API key" : "\(http.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: http.statusCode)) from \(host)")
        }
        return (data, http)
    }

    static func bookId(_ sourceId: Int, _ href: String) -> String { String(sha1Hex("\(sourceId)|\(href)").prefix(20)) }

    // MARK: Formats

    static let formatPref = ["epub", "pdf", "cbz", "cbr", "audio"]

    static func formatOf(_ type: String?, _ href: String?) -> String {
        let t = (type ?? "").lowercased()
        let h = String((href ?? "").lowercased().split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        if t.contains("epub") || h.hasSuffix(".epub") || h.hasSuffix("/epub") { return "epub" }
        if t.contains("pdf") || h.hasSuffix(".pdf") || h.hasSuffix("/pdf") { return "pdf" }
        if t.hasPrefix("audio/") || h.reTest("\\.(mp3|m4b|m4a|aac|flac|ogg)$") { return "audio" }
        if t.contains("x-abs-audio") { return "audio" }
        if t.contains("cbr") || t.contains("comicbook-rar") || t.contains("rar") || h.hasSuffix(".cbr") { return "cbr" }
        if t.contains("cbz") || t.contains("comicbook+zip") || t.contains("comic") || t == "application/zip" || h.reTest("\\.(cbz|zip)$") { return "cbz" }
        if t.contains("mobi") || t.contains("kindle") || h.reTest("\\.(mobi|azw3?)$") { return "mobi" }
        return ""
    }

    static func best(_ acqs: [Acquisition]) -> Acquisition? {
        acqs.map { Acquisition(href: $0.href, type: $0.type, format: formatOf($0.type, $0.href)) }
            .filter { !($0.format ?? "").isEmpty && $0.format != "mobi" }
            .min { (formatPref.firstIndex(of: $0.format ?? "") ?? 99) < (formatPref.firstIndex(of: $1.format ?? "") ?? 99) }
    }

    // MARK: Parsing

    static func parse(_ data: Data, base: String, contentType: String = "") throws -> ParsedFeed {
        let head = String(decoding: data.prefix(64), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if contentType.contains("json") || head.hasPrefix("{") {
            guard let j = try? jsonObject(data) as? JSON else { throw LocalError(422, "The library sent a feed Folio couldn't read") }
            return opds2(j, base: base)
        }
        guard let root = XNode.parse(data), root.name == "feed" else { throw LocalError(422, "Not an OPDS feed (no <feed> element). Check the URL.") }
        struct L { let rel, href, type: String }
        let links = root.all("link").map { L(rel: $0["rel"] ?? "", href: resolveURL($0["href"], base: base), type: $0["type"] ?? "") }
        func first(_ p: (L) -> Bool) -> String { links.first(where: p)?.href ?? "" }
        var f = ParsedFeed()
        f.title = decodeEntities(root.text(of: "title"))
        f.entries = root.all("entry").map { atomEntry($0, base: base) }
        f.next = first { $0.rel == "next" }
        f.prev = first { $0.rel == "previous" || $0.rel == "prev" }
        f.start = first { $0.rel == "start" }
        f.search = first { $0.rel == "search" && $0.type.contains("atom") }.nilIfEmpty ?? first { $0.rel == "search" }
        f.searchType = links.first { $0.rel == "search" }?.type ?? ""
        f.newest = first { $0.rel.contains("sort/new") }
        return f
    }

    static func atomEntry(_ e: XNode, base: String) -> Entry {
        struct L { let rel, href, type: String }
        let links = e.all("link").map { L(rel: $0["rel"] ?? "", href: resolveURL($0["href"], base: base), type: $0["type"] ?? "") }
        let acqs = links.filter { $0.rel.contains("opds-spec.org/acquisition") && !$0.rel.contains("/borrow") && !$0.rel.contains("/buy") }
        let image = links.first { $0.rel == "http://opds-spec.org/image" || $0.rel == "http://opds-spec.org/cover" || $0.rel == "x-stanza-cover-image" }
        let thumb = links.first { $0.rel.contains("image/thumbnail") || $0.rel == "x-stanza-cover-image-thumbnail" }
        let nav = links.first { (($0.type.contains("atom+xml") || $0.type.contains("opds")) && !$0.rel.contains("acquisition") && !$0.rel.contains("image") && $0.rel != "alternate") || $0.rel == "subsection" }
        let authors = (e.all("author").map { $0.text(of: "name") } + e.all("creator").map { $0.deepText.trimmed }).filter { !$0.isEmpty }
        let summary = stripHtml(e.text(of: "summary").nilIfEmpty ?? e.text(of: "content"))
        let cats = e.all("category").compactMap { ($0["label"] ?? $0["term"])?.nilIfEmpty }
        var series = "", seriesIndex = ""
        if let m = summary.reMatch("SERIES:\\s*([^\\n]+?)\\s*\\[(\\d+(?:\\.\\d+)?)\\]", .caseInsensitive) ?? summary.reMatch("Series:\\s*([^\\n]+?)\\s*#\\s*(\\d+(?:\\.\\d+)?)", .caseInsensitive) {
            series = m[1]; seriesIndex = m[2]
        }
        let acquisitions = acqs.map { Acquisition(href: $0.href, type: $0.type, format: formatOf($0.type, $0.href)) }
        let bestAcq = best(acquisitions)
        var out = Entry(id: e.text(of: "id").nilIfEmpty ?? nav?.href.nilIfEmpty ?? bestAcq?.href ?? e.text(of: "title"),
                        kind: acqs.isEmpty ? "nav" : "book",
                        title: decodeEntities(e.text(of: "title")).nilIfEmpty ?? "Untitled")
        out.authors = authors
        out.summary = summary
        out.categories = cats
        out.series = series
        out.seriesIndex = seriesIndex
        out.updated = e.text(of: "updated").nilIfEmpty ?? e.text(of: "published").nilIfEmpty ?? e.text(of: "issued")
        out.cover = image?.href ?? thumb?.href ?? ""
        out.thumb = thumb?.href ?? image?.href ?? ""
        out.href = nav?.href ?? ""
        out.acquisitions = acquisitions
        out.format = bestAcq?.format ?? ""
        return out
    }

    static func opds2(_ j: JSON, base: String) -> ParsedFeed {
        let abs = { (h: String) in resolveURL(h, base: base) }
        func rels(_ l: JSON) -> [String] { if let a = l["rel"] as? [String] { return a }; return [l.str("rel")] }
        func pub(_ p: JSON) -> Entry {
            let m = p.obj("metadata")
            let acqs = p.list("links").filter { rels($0).contains { $0.contains("acquisition") } }
                .map { Acquisition(href: abs($0.str("href")), type: $0.str("type"), format: formatOf($0.str("type"), $0.str("href"))) }
            let images = p.list("images")
            let authors: [String] = {
                if let s = m["author"] as? String { return [s] }
                if let a = m["author"] as? [Any] { return a.compactMap { ($0 as? String) ?? ($0 as? JSON)?.str("name") } }
                if let o = m["author"] as? JSON { return [o.str("name")] }
                return []
            }().filter { !$0.isEmpty }
            let subjects: [String] = (m["subject"] as? [Any] ?? []).compactMap { ($0 as? String) ?? ($0 as? JSON)?.str("name") }
            let belongs = m.obj("belongsTo")
            let series = (belongs["series"] as? [JSON])?.first ?? belongs.obj("series")
            var e = Entry(id: m.str("identifier").nilIfEmpty ?? acqs.first?.href ?? m.str("title"), kind: "book", title: m.str("title").nilIfEmpty ?? "Untitled")
            e.authors = authors
            e.summary = stripHtml(m.str("description"))
            e.categories = subjects
            e.series = series.str("name")
            e.seriesIndex = series.str("position")
            e.updated = m.str("modified").nilIfEmpty ?? m.str("published")
            e.cover = abs(images.first?.str("href") ?? "")
            e.thumb = abs(images.last?.str("href") ?? images.first?.str("href") ?? "")
            e.href = ""
            e.acquisitions = acqs
            e.format = best(acqs)?.format ?? ""
            return e
        }
        func navi(_ n: JSON) -> Entry {
            var e = Entry(id: abs(n.str("href")), kind: "nav", title: n.str("title").nilIfEmpty ?? "Untitled")
            e.href = abs(n.str("href")); e.authors = []; e.acquisitions = []
            return e
        }
        var f = ParsedFeed()
        f.title = j.obj("metadata").str("title")
        f.entries = j.list("navigation").map(navi) + j.list("publications").map(pub)
        f.groups = j.list("groups").map { g in
            FeedGroup(title: g.obj("metadata").str("title"), href: abs(g.list("links").first { rels($0).contains("self") }?.str("href") ?? "").nilIfEmpty,
                      entries: g.list("navigation").map(navi) + g.list("publications").map(pub))
        }
        func L(_ rel: String) -> String { abs(j.list("links").first { rels($0).contains(rel) }?.str("href") ?? "") }
        f.next = L("next"); f.prev = L("previous"); f.start = L("start"); f.search = L("search")
        return f
    }

    static func fetchFeed(_ s: LibraryRef, _ url: String) async throws -> ParsedFeed {
        if s.type == "audiobookshelf" { return try await ABS.feed(s, url) }
        let (data, res) = try await fetch(s, url)
        return try parse(data, base: res.url?.absoluteString ?? url, contentType: res.value(forHTTPHeaderField: "Content-Type") ?? "")
    }

    // MARK: Discovery

    static func searchTemplate(_ s: LibraryRef, root: ParsedFeed) async -> String {
        let t = root.search
        if t.isEmpty { return "" }
        let fixed = t.replacingOccurrences(of: "%7B", with: "{").replacingOccurrences(of: "%7D", with: "}")
        if fixed.contains("{searchTerms}") { return fixed }
        if root.searchType.contains("opensearch") || !fixed.contains("{") {
            if let r = try? await fetch(s, t), let doc = XNode.parse(r.0) {
                let res = r.1
                let urls = doc.all("Url")
                if let u = urls.first(where: { ($0["type"] ?? "").contains("atom") }) ?? urls.first, let tpl = u["template"] {
                    return resolveURL(tpl, base: res.url?.absoluteString ?? t).replacingOccurrences(of: "%7B", with: "{").replacingOccurrences(of: "%7D", with: "}")
                }
            }
        }
        return ""
    }

    static func recentUrl(_ s: LibraryRef, root: ParsedFeed) -> String {
        if !s.recentUrl.isEmpty { return s.recentUrl }
        if !root.newest.isEmpty { return root.newest }
        let navs = root.entries.filter { $0.kind == "nav" && !($0.href ?? "").isEmpty }
        for p in ["recently added|latest books|newest books|new books|new releases|recent additions", "\\b(new|newest|latest|recent|recently)\\b"] {
            if let hit = navs.first(where: { $0.title.reTest(p, .caseInsensitive) && !$0.title.reTest("series", .caseInsensitive) }) ?? navs.first(where: { $0.title.reTest(p, .caseInsensitive) }) {
                return hit.href ?? ""
            }
        }
        if s.type == "komga", let u = URL(string: "/opds/v1.2/books/latest", relativeTo: URL(string: s.url)) { return u.absoluteString }
        if s.type == "calibre-web" {
            let base = s.url.hasSuffix("/") ? s.url : s.url.reReplace("opds/?$", "") + "/"
            return resolveURL("opds/new", base: base)
        }
        return ""
    }
}

/// Audiobookshelf, shown as Folio feeds (libraries → items, newest first).
enum ABS {
    static func base(_ s: LibraryRef) -> String { s.url.reReplace("/+$", "") }

    static func json(_ s: LibraryRef, _ path: String) async throws -> JSON {
        let (data, _) = try await OPDS.fetch(s, base(s) + path)
        return (try? jsonObject(data) as? JSON) ?? [:]
    }

    static func entry(_ s: LibraryRef, _ it: JSON) -> Entry {
        let m = it.obj("media"), md = m.obj("metadata"), id = it.str("id")
        var acqs: [Acquisition] = []
        let hasAudio = m.num("numTracks") > 0 || !m.list("tracks").isEmpty || m.num("numAudioFiles") > 0 || !m.list("audioFiles").isEmpty || m.num("duration") > 0
        if m.has("ebookFormat") || m.has("ebookFile") {
            let pdf = m.str("ebookFormat") == "pdf"
            acqs.append(Acquisition(href: "\(base(s))/api/items/\(id)/ebook", type: pdf ? "application/pdf" : "application/epub+zip", format: pdf ? "pdf" : "epub"))
        }
        if hasAudio { acqs.append(Acquisition(href: "\(base(s))/api/items/\(id)?expanded=1", type: "application/x-abs-audio", format: "audio")) }
        let authors = md.str("authorName").nilIfEmpty.map { [$0] } ?? md.list("authors").map { $0.str("name") }
        let seriesName = md.str("seriesName").nilIfEmpty ?? md.list("series").first?.str("name") ?? ""
        var e = Entry(id: id, kind: "book", title: md.str("title").nilIfEmpty ?? id)
        e.authors = authors
        e.summary = md.str("description").reReplace("<[^>]+>", "")
        e.categories = md["genres"] as? [String] ?? []
        e.series = seriesName.reReplace("\\s*#[\\d.]+$", "")
        e.seriesIndex = seriesName.reMatch("#([\\d.]+)$")?[1] ?? md.list("series").first?.str("sequence") ?? ""
        let added = it.num("addedAt")
        e.updated = added > 0 ? isoString(ms: added) : ""
        e.cover = "\(base(s))/api/items/\(id)/cover?width=480"
        e.thumb = "\(base(s))/api/items/\(id)/cover?width=240"
        e.href = ""
        e.acquisitions = acqs
        e.format = acqs.first?.format ?? ""
        e.absId = id
        return e
    }

    static func feed(_ s: LibraryRef, _ url: String) async throws -> ParsedFeed {
        guard let comps = URLComponents(string: url), let m = comps.path.reMatch("/api/libraries/([^/]+)/items$") else {
            let libs = try await json(s, "/api/libraries").list("libraries")
            var f = ParsedFeed()
            f.title = "Audiobookshelf"
            f.entries = libs.map { l in
                var e = Entry(id: l.str("id"), kind: "nav", title: l.str("name"))
                e.summary = l.str("mediaType") == "podcast" ? "Podcasts" : "Library"
                e.href = "\(base(s))/api/libraries/\(l.str("id"))/items?sort=addedAt&desc=1&limit=50&page=0&minified=1"
                e.acquisitions = []
                return e
            }
            f.newest = f.entries.first?.href ?? ""
            return f
        }
        _ = m
        let q = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let page = Int(q["page"] ?? "0") ?? 0, limit = Int(q["limit"] ?? "50") ?? 50
        let data = try await json(s, comps.percentEncodedPath + (comps.percentEncodedQuery.map { "?" + $0 } ?? ""))
        var f = ParsedFeed()
        f.entries = data.list("results").filter { $0.str("mediaType") != "podcast" }.map { entry(s, $0) }
        if Double((page + 1) * limit) < data.num("total") {
            var c = comps
            c.queryItems = (comps.queryItems ?? []).map { $0.name == "page" ? URLQueryItem(name: "page", value: String(page + 1)) : $0 }
            if !(c.queryItems ?? []).contains(where: { $0.name == "page" }) { c.queryItems?.append(URLQueryItem(name: "page", value: String(page + 1))) }
            f.next = c.string ?? ""
        }
        return f
    }

    static func search(_ s: LibraryRef, _ q: String) async throws -> [Entry] {
        var out: [Entry] = []
        for l in try await json(s, "/api/libraries").list("libraries") {
            let r = try await json(s, "/api/libraries/\(l.str("id"))/search?q=\(queryEncode(q))&limit=25")
            out += r.list("book").map { entry(s, $0.obj("libraryItem")) }
        }
        return out
    }

    struct TrackInfo { let index: Int; let duration: Double; let startOffset: Double; let contentUrl: String }

    static func tracks(_ s: LibraryRef, _ itemId: String) async throws -> [TrackInfo] {
        let it = try await json(s, "/api/items/\(itemId)?expanded=1")
        let media = it.obj("media")
        let tracks = media.list("tracks")
        if !tracks.isEmpty {
            return tracks.enumerated().map { i, t in TrackInfo(index: i, duration: t.num("duration"), startOffset: t.num("startOffset"), contentUrl: t.str("contentUrl")) }
        }
        var offset = 0.0
        return media.list("audioFiles").enumerated().map { i, f in
            defer { offset += f.num("duration") }
            return TrackInfo(index: i, duration: f.num("duration"), startOffset: offset, contentUrl: "/api/items/\(itemId)/file/\(f.str("ino"))")
        }
    }

    static func getProgress(_ s: LibraryRef, _ itemId: String) async -> JSON? { try? await json(s, "/api/me/progress/\(itemId)") }

    static func setProgress(_ s: LibraryRef, _ itemId: String, _ body: JSON) async throws {
        _ = try await OPDS.fetch(s, "\(base(s))/api/me/progress/\(itemId)", method: "PATCH", body: jsonData(body), headers: ["Content-Type": "application/json"])
    }
}
