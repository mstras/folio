import Foundation
import PDFKit

// "Story so far", character lists and the AI dictionary fallback, running on the device.
// Same prompts and spoiler rules as the server (server/src/recap.js); the provider is called directly.

struct TextUnit { let index: Int; let title: String; let text: String }

enum BookText {
    static func units(file: URL, format: String) throws -> [TextUnit] {
        if format == "pdf" { return pdfUnits(file) }
        return try epubUnits(file)
    }

    static func pdfUnits(_ file: URL) -> [TextUnit] {
        guard let doc = PDFDocument(url: file) else { return [] }
        return (0..<doc.pageCount).map { i in
            TextUnit(index: i, title: "Page \(i + 1)", text: (doc.page(at: i)?.string ?? "").reReplace("[ \\t]+", " ").trimmed)
        }
    }

    static func posixDir(_ p: String) -> String {
        guard let i = p.lastIndex(of: "/") else { return "." }
        return String(p[..<i])
    }
    static func posixJoin(_ dir: String, _ rel: String) -> String { normalize(dir == "." || dir.isEmpty ? rel : dir + "/" + rel) }
    static func normalize(_ p: String) -> String {
        var out: [Substring] = []
        for seg in p.split(separator: "/", omittingEmptySubsequences: true) {
            if seg == "." { continue }
            if seg == ".." { if !out.isEmpty { out.removeLast() }; continue }
            out.append(seg)
        }
        return out.joined(separator: "/")
    }

    static func epubUnits(_ file: URL) throws -> [TextUnit] {
        let zip = try ZipReader(url: file)
        guard let container = XNode.parse(zip.string("META-INF/container.xml")),
              let opfPath = container.child("rootfiles")?.all("rootfile").first?["full-path"] else { throw LocalError(422, "Invalid EPUB (no OPF)") }
        let opfDir = posixDir(opfPath)
        guard let opf = XNode.parse(zip.string(opfPath)) else { throw LocalError(422, "Invalid EPUB (unreadable OPF)") }
        struct Item { let href: String; let props: String }
        var manifest: [String: Item] = [:]
        for i in opf.child("manifest")?.all("item") ?? [] {
            if let id = i["id"], let href = i["href"] { manifest[id] = Item(href: href.removingPercentEncoding ?? href, props: i["properties"] ?? "") }
        }
        let spine = opf.child("spine")
        var titles: [String: String] = [:]
        // EPUB 3 nav document
        if let nav = manifest.values.first(where: { $0.props.contains("nav") }) {
            let navPath = posixJoin(opfDir, nav.href)
            let html = zip.string(navPath)
            for m in html.reAll("<a[^>]+href=\"([^\"#]+)[^\"]*\"[^>]*>([\\s\\S]*?)</a>", .caseInsensitive) {
                let target = posixJoin(posixDir(navPath), m[1].removingPercentEncoding ?? m[1])
                if titles[target] == nil { titles[target] = stripHtml(m[2]) }
            }
        }
        // EPUB 2 NCX
        if titles.isEmpty, let ncxId = spine?["toc"], let ncx = manifest[ncxId] {
            let ncxPath = posixJoin(opfDir, ncx.href)
            func walk(_ pts: [XNode]) {
                for p in pts {
                    if let src = p.child("content")?["src"] {
                        let clean = String(src.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
                        let k = posixJoin(posixDir(ncxPath), clean.removingPercentEncoding ?? clean)
                        if titles[k] == nil { titles[k] = decodeEntities(p.child("navLabel")?.text(of: "text") ?? "") }
                    }
                    walk(p.all("navPoint"))
                }
            }
            if let root = XNode.parse(zip.string(ncxPath)) { walk(root.child("navMap")?.all("navPoint") ?? []) }
        }
        var lastTitle = ""
        return (spine?.all("itemref") ?? []).enumerated().map { index, ref in
            guard let item = ref["idref"].flatMap({ manifest[$0] }) else { return TextUnit(index: index, title: lastTitle, text: "") }
            let full = posixJoin(opfDir, item.href)
            let html = zip.string(full)
            let body = html.reMatch("<body[^>]*>([\\s\\S]*)</body>", .caseInsensitive)?[1] ?? html
            let heading = body.reMatch("<h[1-3][^>]*>([\\s\\S]*?)</h[1-3]>", .caseInsensitive).map { stripHtml($0[1]) } ?? ""
            let title = titles[full] ?? heading.nilIfEmpty ?? lastTitle
            lastTitle = title
            return TextUnit(index: index, title: title, text: stripHtml(body))
        }
    }
}

extension LocalBackend {
    static let system = """
    You help a reader who is partway through a book.
    Rules:
    - Use ONLY the text you are given. Never use outside knowledge of this book, its sequels, adaptations or reviews.
    - Never reveal or hint at anything that happens after the point where the provided text ends. No foreshadowing, no speculation.
    - Write warmly and clearly, in present tense.
    """

    func aiConfigured() -> Bool {
        let ai = store.state.settings.ai
        switch ai.provider {
        case "gemini": return !SecretStore.get(SecretStore.geminiKey).isEmpty
        case "ollama": return !ai.ollamaUrl.isEmpty
        case "openai": return !SecretStore.get(SecretStore.openaiKey).isEmpty && !ai.openaiBase.isEmpty
        default: return false
        }
    }

    // MARK: Provider call

    func complete(_ system: String, _ user: String, maxTokens: Int = 1200) async throws -> String {
        guard aiConfigured() else { throw LocalError(412, "No AI provider configured. Add one in Settings → Story so far.") }
        let ai = store.state.settings.ai
        func post(_ url: String, _ body: JSON, _ headers: [String: String]) async throws -> (Int, JSON) {
            guard let u = URL(string: url) else { throw LocalError(400, "The AI address doesn't look right") }
            var r = URLRequest(url: u, timeoutInterval: 300)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            r.httpBody = jsonData(body)
            do {
                let (d, res) = try await URLSession.shared.data(for: r)
                return ((res as? HTTPURLResponse)?.statusCode ?? 0, (try? jsonObject(d) as? JSON) ?? [:])
            } catch let e as URLError where e.code == .timedOut { throw LocalError(504, "The AI provider timed out") }
        }
        switch ai.provider {
        case "gemini":
            // Recaps don't need extended reasoning, and Gemini bills thinking tokens as output.
            let model = ai.geminiModel
            let thinking: JSON? = model.reTest("gemini-[3-9]") ? ["thinkingLevel": "low"] : model.contains("2.5-flash") ? ["thinkingBudget": 0] : nil
            let url = "https://generativelanguage.googleapis.com/v1beta/models/\(queryEncode(model)):generateContent"
            func body(_ withThinking: Bool) -> JSON {
                var gen: JSON = ["temperature": 0.4, "maxOutputTokens": maxTokens * 4]
                if withThinking, let thinking { gen["thinkingConfig"] = thinking }
                return ["systemInstruction": ["parts": [["text": system]]], "contents": [["role": "user", "parts": [["text": user]]]], "generationConfig": gen]
            }
            let key = ["x-goog-api-key": SecretStore.get(SecretStore.geminiKey)]
            var (code, j) = try await post(url, body(true), key)
            if code == 400, thinking != nil, j.obj("error").str("message").lowercased().contains("think") { (code, j) = try await post(url, body(false), key) }
            guard (200..<300).contains(code) else { throw LocalError(502, j.obj("error").str("message").nilIfEmpty ?? "Gemini error \(code)") }
            let parts = j.list("candidates").first?.obj("content").list("parts") ?? []
            return parts.filter { ($0["thought"] as? Bool) != true }.map { $0.str("text") }.joined().trimmed
        case "ollama":
            let body: JSON = ["model": ai.ollamaModel, "stream": false, "options": ["temperature": 0.4, "num_ctx": 16384],
                              "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            let (code, j) = try await post(ai.ollamaUrl.reReplace("/$", "") + "/api/chat", body, [:])
            guard (200..<300).contains(code) else { throw LocalError(502, j.str("error").nilIfEmpty ?? "Ollama error \(code)") }
            return j.obj("message").str("content").reReplace("<think>[\\s\\S]*?</think>", "").trimmed
        default:
            let body: JSON = ["model": ai.openaiModel, "temperature": 0.4, "max_tokens": maxTokens,
                              "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            let (code, j) = try await post(ai.openaiBase.reReplace("/$", "") + "/chat/completions", body, ["Authorization": "Bearer \(SecretStore.get(SecretStore.openaiKey))"])
            guard (200..<300).contains(code) else { throw LocalError(502, j.obj("error").str("message").nilIfEmpty ?? "AI error \(code)") }
            return (j.list("choices").first?.obj("message").str("content") ?? "").trimmed
        }
    }

    // MARK: Read context (identical strategy to the server)

    static let chunkSize = 14000, directLimit = 40000, recentSize = 15000

    static func cutAtFraction(_ text: String, _ fraction: Double) -> String {
        if fraction >= 0.999 { return text }
        let chars = Array(text)
        var end = Int(Double(chars.count) * max(0, fraction))
        let window = String(chars[min(end, chars.count)..<min(end + 300, chars.count)])
        if let m = regex("[.!?…”\"]\\s").firstMatch(in: window, range: window.fullRange), let r = Range(m.range, in: window) {
            end += window.distance(from: window.startIndex, to: r.lowerBound) + 1
        }
        return String(chars[0..<min(end, chars.count)])
    }

    static func chunkUnits(_ units: [TextUnit]) -> [String] {
        var chunks: [String] = [], cur = ""
        for u in units {
            if u.text.trimmed.isEmpty { continue }
            let block = (u.title.isEmpty ? "" : "[\(u.title)]\n") + u.text
            if block.count > chunkSize {
                if !cur.isEmpty { chunks.append(cur); cur = "" }
                let chars = Array(block)
                stride(from: 0, to: chars.count, by: chunkSize).forEach { chunks.append(String(chars[$0..<min($0 + chunkSize, chars.count)])) }
                continue
            }
            if cur.count + block.count > chunkSize && !cur.isEmpty { chunks.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : "\n\n") + block
        }
        if !cur.isEmpty { chunks.append(cur) }
        return chunks
    }

    private func setJob(_ id: String, _ f: (inout RecapJob) -> Void) { if var j = jobs[id] { f(&j); jobs[id] = j } }

    private func cachedComplete(_ key: String, _ user: String, maxTokens: Int) async throws -> String {
        if let hit = store.cached(key) { return hit }
        let out = try await complete(Self.system, user, maxTokens: maxTokens)
        store.cache(key, out)
        return out
    }

    func readContext(_ b: LBook, chapterIndex: Int, chapterFraction: Double, job: String) async throws -> String {
        let file = try await ensureFile(b.id)
        let format = b.format
        let units = try await Task.detached(priority: .userInitiated) { try BookText.units(file: file, format: format) }.value
        let idx = max(0, chapterIndex), frac = min(1, max(0, chapterFraction))
        let before = Array(units.prefix(idx))
        let current = idx < units.count ? TextUnit(index: idx, title: units[idx].title, text: Self.cutAtFraction(units[idx].text, frac)) : nil
        let all = before + (current.map { [$0] } ?? [])
        let total = all.reduce(0) { $0 + $1.text.count }
        if total < 200 { throw LocalError(422, "You haven't read enough yet.") }
        let where_ = (current?.title.isEmpty == false) ? "The reader stopped in \"\(current!.title)\"." : ""
        let head = "Book: \"\(b.title)\"\(b.authors.isEmpty ? "" : " by " + b.authors). \(where_)"
        if total <= Self.directLimit {
            setJob(job) { $0 = RecapJob(status: $0.status, done: 0, total: 1, stage: $0.stage, result: nil, error: nil) }
            return "\(head)\nHere is everything the reader has read so far:\n\n" + all.map { ($0.title.isEmpty ? "" : "[\($0.title)]\n") + $0.text }.joined(separator: "\n\n")
        }
        var recentText = current?.text ?? ""
        var earlier = before
        if recentText.count > Self.recentSize, let c = current {
            let chars = Array(recentText)
            earlier = before + [TextUnit(index: c.index, title: c.title, text: String(chars[0..<(chars.count - Self.recentSize)]))]
            recentText = String(chars[(chars.count - Self.recentSize)...])
        }
        if recentText.count < 4000, let last = before.last { recentText = String(last.text.suffix(6000 - recentText.count)) + "\n\n" + recentText }
        let chunks = Self.chunkUnits(earlier)
        setJob(job) { $0 = RecapJob(status: "running", done: 0, total: chunks.count + 1, stage: "Summarising what you have read…", result: nil, error: nil) }
        let titleLine = "Book: \"\(b.title)\"\(b.authors.isEmpty ? "" : " by " + b.authors)."
        let parallel = store.state.settings.ai.provider == "ollama" ? 1 : 4
        var summaries = [String](repeating: "", count: chunks.count)
        var next = 0
        while next < chunks.count {
            let batch = Array(next..<min(next + parallel, chunks.count))
            try await withThrowingTaskGroup(of: (Int, String).self) { g in
                for k in batch {
                    let text = chunks[k]
                    g.addTask {
                        let s = try await self.cachedComplete("c:" + sha1Hex(text), """
                        \(titleLine)
                        This is part \(k + 1) of \(chunks.count) of what the reader has read so far. Summarise it in 120-200 words: key events in order, characters introduced (with who they are), relationships, and any important objects, places or mysteries. Plain prose, no headings.

                        TEXT:
                        \(text)
                        """, maxTokens: 500)
                        return (k, s)
                    }
                }
                for try await (k, s) in g { summaries[k] = s; setJob(job) { $0 = RecapJob(status: $0.status, done: ($0.done ?? 0) + 1, total: $0.total, stage: $0.stage, result: nil, error: nil) } }
            }
            next += parallel
        }
        while summaries.joined().count > 24000 {
            setJob(job) { $0 = RecapJob(status: $0.status, done: $0.done, total: $0.total, stage: "Condensing…", result: nil, error: nil) }
            var merged: [String] = []
            for i in stride(from: 0, to: summaries.count, by: 8) {
                let text = summaries[i..<min(i + 8, summaries.count)].joined(separator: "\n\n")
                merged.append(try await cachedComplete("m:" + sha1Hex(text), "Book: \"\(b.title)\". Merge these consecutive section summaries into one summary of 250-400 words, keeping the chronology, main characters and unresolved threads.\n\n\(text)", maxTokens: 800))
            }
            summaries = merged
        }
        return """
        \(head)
        Summaries of everything the reader read earlier, in order:
        \(summaries.enumerated().map { "(\($0.offset + 1)) \($0.element)" }.joined(separator: "\n\n"))

        The most recent passage they read, verbatim (the text ends exactly where they stopped):
        \(recentText)
        """
    }

    // MARK: Jobs

    private func position(_ b: LBook, _ body: JSON) -> (Int, Double) {
        if body.has("chapterIndex") { return (Int(body.num("chapterIndex")), body.has("chapterFraction") ? body.num("chapterFraction") : 1) }
        let p = store.state.progress[b.id] ?? LProgress()
        return (p.chapterIndex, p.chapterFraction)
    }
    private static func posKey(_ i: Int, _ f: Double) -> String { "\(max(0, i)):\(Int(min(1, max(0, f)) * 20))" }

    private func run(_ key: String, work: @escaping @Sendable (String) async throws -> String) -> String {
        if jobs.count > 50 { jobs = jobs.filter { $0.value.status == "running" } }
        let id = UUID().uuidString.lowercased()
        if let hit = store.cached(key) { jobs[id] = RecapJob(status: "done", done: 1, total: 1, stage: nil, result: hit, error: nil); return id }
        jobs[id] = RecapJob(status: "running", done: 0, total: 1, stage: "Reading the book…", result: nil, error: nil)
        Task {
            do {
                let result = try await work(id)
                self.finish(id, key: key, result: result)
            } catch { self.fail(id, error.localizedDescription) }
        }
        return id
    }
    private func finish(_ id: String, key: String, result: String) {
        store.cache(key, result)
        setJob(id) { $0 = RecapJob(status: "done", done: $0.total, total: $0.total, stage: nil, result: result, error: nil) }
    }
    private func fail(_ id: String, _ message: String) { setJob(id) { $0 = RecapJob(status: "error", done: $0.done, total: $0.total, stage: nil, result: nil, error: message) } }

    func startRecap(_ bookId: String, _ body: JSON) async throws -> String {
        guard let b = store.book(bookId) else { throw LocalError(404, "Book not found") }
        guard ["epub", "pdf"].contains(b.format) else { throw LocalError(422, "Recaps are available for EPUB and PDF books") }
        guard aiConfigured() else { throw LocalError(412, "No AI provider configured. Add one in Settings → Story so far.") }
        let (i, f) = position(b, body)
        return run("r:\(b.id):\(Self.posKey(i, f))") { job in
            let ctx = try await self.readContext(b, chapterIndex: i, chapterFraction: f, job: job)
            await self.stage(job, "Writing your recap…")
            return try await self.complete(Self.system, """
            \(ctx)

            Respond in Markdown with exactly these sections:
            ## The story so far
            (2–4 short paragraphs, most detail on recent events)
            ## Where you left off
            (2–4 sentences describing the exact scene the text ends on)
            ## Who's who
            (bullet list of up to 8 important characters: **Name** — who they are and their situation right now)
            """, maxTokens: 1200)
        }
    }

    private func stage(_ job: String, _ text: String) { setJob(job) { $0 = RecapJob(status: $0.status, done: $0.done, total: $0.total, stage: text, result: nil, error: nil) } }

    private func seriesContext(_ b: LBook) -> String {
        guard !b.series.isEmpty else { return "" }
        let others = store.state.books.values.filter { o in
            !o.deleted && o.series == b.series && o.id != b.id && (o.finishedAt > 0 || (store.state.progress[o.id]?.percent ?? 0) >= 0.98)
        }
        let parts = others.compactMap { o in store.cached("chlatest:\(o.id)").map { "From \"\(o.title)\"\(o.seriesIndex.isEmpty ? "" : " (book \(o.seriesIndex))"):\n\($0)" } }
        return parts.isEmpty ? "" : "\n\nCharacters the reader already knows from earlier books in the \"\(b.series)\" series (JSON):\n" + parts.joined(separator: "\n\n")
    }

    func startCharacters(_ bookId: String, _ body: JSON) async throws -> String {
        guard let b = store.book(bookId) else { throw LocalError(404, "Book not found") }
        guard ["epub", "pdf"].contains(b.format) else { throw LocalError(422, "Character lists are available for EPUB and PDF books") }
        guard aiConfigured() else { throw LocalError(412, "No AI provider configured. Add one in Settings → Story so far.") }
        let (i, f) = position(b, body)
        let series = seriesContext(b)
        return run("ch:\(b.id):\(Self.posKey(i, f))") { job in
            let ctx = try await self.readContext(b, chapterIndex: i, chapterFraction: f, job: job)
            await self.stage(job, "Listing the characters…")
            let raw = try await self.complete(Self.system, """
            \(ctx)\(series)

            List the characters the reader has met so far (up to 25, most important first). Respond with ONLY a JSON array, no Markdown fences:
            [{"name": "...", "aka": "other names or titles, or empty", "role": "one short phrase", "description": "1–2 sentences: who they are and where things stand for them now", "fromEarlierBook": true|false}]
            Only include what the provided text establishes. Mark fromEarlierBook true for characters known only from earlier books in the series.
            """, maxTokens: 1800)
            guard let arr = raw.reMatch("\\[[\\s\\S]*\\]")?[0], let list = try? jsonObject(Data(arr.utf8)) as? [JSON] else {
                throw LocalError(502, "The AI returned an unreadable character list. Try again.")
            }
            let clean: [JSON] = list.filter { !$0.str("name").isEmpty }.prefix(25).map { (c: JSON) -> JSON in
                ["name": c.str("name"), "aka": c.str("aka"), "role": c.str("role"), "description": c.str("description"), "fromEarlierBook": (c["fromEarlierBook"] as? Bool) ?? false]
            }
            let out = String(decoding: jsonData(clean), as: UTF8.self)
            await self.cacheLatest(b.id, out)
            return out
        }
    }
    private func cacheLatest(_ id: String, _ v: String) { store.cache("chlatest:\(id)", v) }

    // MARK: Dictionary

    func define(_ word: String, lang: String, context: String) async throws -> Definition {
        let w = word.trimmed.reReplace("^[^\\p{L}]+|[^\\p{L}'-]+$", "").lowercased()
        if w.isEmpty || w.count > 60 { throw LocalError(400, "Select a single word or short phrase") }
        let lang = String(lang.prefix(5))
        if let u = URL(string: "https://api.dictionaryapi.dev/api/v2/entries/\(queryEncode(lang))/\(queryEncode(w))"),
           let r = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 8)),
           (r.1 as? HTTPURLResponse)?.statusCode == 200, let data = try? jsonObject(r.0) as? [JSON], !data.isEmpty {
            let phonetic = data.first { !$0.str("phonetic").isEmpty }?.str("phonetic") ?? data[0].list("phonetics").first { !$0.str("text").isEmpty }?.str("text") ?? ""
            let meanings = data.flatMap { $0.list("meanings") }.prefix(4).map { m in
                Definition.Meaning(partOfSpeech: m.str("partOfSpeech"), definitions: m.list("definitions").prefix(3).map { $0.str("definition") })
            }
            return Definition(word: data[0].str("word").nilIfEmpty ?? w, source: "dictionary", phonetic: phonetic, meanings: Array(meanings))
        }
        guard aiConfigured() else { throw LocalError(404, "No definition found for “\(w)”") }
        let ctx = context.isEmpty ? "" : ", as it is used in this sentence: \"\(String(context.prefix(400)))\""
        let text = try await complete("You are a concise dictionary. Answer in plain text, no preamble.",
                                      "Define \"\(w)\" in at most two short sentences\(ctx). If it is a name of a person or place in fiction, say so briefly.", maxTokens: 120)
        return Definition(word: w, source: "ai", phonetic: "", meanings: [.init(partOfSpeech: "", definitions: [text])])
    }
}
