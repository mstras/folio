package com.strasserco.folio.data

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.io.FileOutputStream
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.ZipFile

data class LocalSummary(val sources: Int, val books: Int)

data class ImportReport(
    val sourcesAdded: Int,
    val booksImported: Int,
    val sessionsImported: Int,
    val annotationsImported: Int,
    val bookIdMap: Map<String, Pair<String, String>>, // oldId -> (newId, format)
)

class LocalBackend(
    val store: LocalStore,
    val booksDir: File,
    val cacheDir: File,
    val secrets: SecretStore,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private data class FeedInfo(
        val root: ParsedFeed,
        val recentUrl: String,
        val searchTemplate: String,
        val atMs: Long,
    )

    private data class RecentCache(
        val atMs: Long,
        val items: List<Entry>,
        val errors: List<RecentError>,
    )

    private val feedInfoCache = ConcurrentHashMap<Int, FeedInfo>()
    @Volatile private var recentCache: RecentCache? = null
    private val jobs = ConcurrentHashMap<String, RecapJob>()

    init {
        booksDir.mkdirs()
        cacheDir.mkdirs()
    }

    fun localSummary(): LocalSummary = LocalSummary(
        sources = store.activeSources().size,
        books = store.activeBooks().size,
    )

    fun ref(s: LSource): LibraryRef = LibraryRef(
        id = s.id,
        type = s.type,
        url = s.url,
        username = s.username,
        password = secrets.get(SecretStore.sourceKey(s.id)),
        recentUrl = s.recentUrl,
    )

    private fun publicSource(s: LSource, shortcuts: List<Shortcut>? = null, error: String? = null): Source =
        Source(
            id = s.id,
            name = s.name,
            type = s.type,
            url = s.url,
            username = s.username.takeIf { it.isNotBlank() },
            hasPassword = secrets.get(SecretStore.sourceKey(s.id)).isNotBlank(),
            recentUrl = s.recentUrl.takeIf { it.isNotBlank() },
            color = s.color,
            shortcuts = shortcuts,
            error = error,
        )

    private fun imgUrl(sid: Int, u: String?): String {
        if (u.isNullOrBlank()) return ""
        return "/api/img?s=$sid&u=${URLEncoder.encode(u, "UTF-8")}"
    }

    private fun decorate(sid: Int, entries: List<Entry>): List<Entry> = entries.map { e ->
        val best = OpdsClient.bestAcquisition(e.acquisitions.orEmpty())
        val bookId = best?.let { OpdsClient.bookId(sid, it.href) }
        val localBook = bookId?.let { store.book(it) }
        val prog = bookId?.let { store.read { s -> s.progress[it] } }
        e.copy(
            sourceId = sid,
            bookId = bookId,
            percent = if (localBook != null) prog?.percent else null,
            finished = (localBook?.finishedAt ?: 0.0) > 0.0,
            opened = (localBook?.lastOpened ?: 0.0) > 0.0,
            coverUrl = imgUrl(sid, e.cover),
            thumbUrl = imgUrl(sid, e.thumb ?: e.cover),
        )
    }

    private fun toPublicBook(b: LBook): Book {
        val p = store.read { it.progress[b.id] }
        val settings = store.read { it.settings }
        val pct = p?.percent ?: 0.0
        val breakMs = settings.recapMinBreakHours * 3_600_000.0
        val longBreak = b.lastOpened > 0.0 && (System.currentTimeMillis() - b.lastOpened) >= breakMs
        val recapOffer = LocalAi.isReady(settings, secrets) &&
            settings.recapMode != "off" &&
            b.format == "epub" &&
            pct >= settings.recapMinPercent &&
            longBreak
        val file = bookFile(b.id, b.format)
        val src = b.sourceId?.let { store.source(it) }
        return Book(
            id = b.id,
            sourceId = b.sourceId,
            title = b.title,
            authors = b.authors,
            series = b.series.takeIf { it.isNotBlank() },
            summary = b.summary.takeIf { it.isNotBlank() },
            format = b.format,
            coverUrl = if (b.sourceId != null && b.cover.isNotBlank()) imgUrl(b.sourceId!!, b.cover) else "",
            downloaded = file.exists() && file.length() > 0L,
            progress = Progress(
                locator = p?.locator ?: "",
                percent = pct,
                chapterIndex = p?.chapterIndex ?: 0,
                chapterTitle = p?.chapterTitle ?: "",
                chapterFraction = p?.chapterFraction ?: 0.0,
                updatedAt = p?.updatedAt ?: 0.0,
            ),
            recapOffer = recapOffer,
            recapMode = settings.recapMode,
            finishedAt = b.finishedAt.takeIf { it > 0.0 },
            lastOpened = b.lastOpened.takeIf { it > 0.0 },
            archived = b.archivedAt > 0.0,
            source = if (src?.type == "audiobookshelf" || b.absId.isNotBlank()) "audiobookshelf" else null,
        )
    }

    fun bookFile(id: String, format: String): File {
        val ext = if (format == "audio") "m4b" else format.ifBlank { "epub" }
        return File(booksDir, "$id.$ext")
    }

    private fun pagesDir(bookId: String): File = File(cacheDir, "pages/$bookId")
    private fun imgCacheDir(): File = File(cacheDir, "img").apply { mkdirs() }

    private suspend fun infoFor(s: LSource, force: Boolean = false): FeedInfo {
        val cached = feedInfoCache[s.id]
        if (cached != null && !force && (System.currentTimeMillis() - cached.atMs) < 30 * 60_000L) {
            return cached
        }
        val r = ref(s)
        val root = OpdsClient.fetchFeed(r, s.url)
        val recent = OpdsClient.recentUrl(r, root)
        val search = if (s.type == "audiobookshelf") "" else OpdsClient.searchTemplate(r, root)
        val info = FeedInfo(root, recent, search, System.currentTimeMillis())
        feedInfoCache[s.id] = info
        return info
    }

    suspend fun handle(method: String, path: String, bodyJson: String? = null): String {
        val uri = runCatching { URI("folio-local://device" + if (path.startsWith("/")) path else "/$path") }
            .getOrElse { throw LocalApiException(400, "Bad request") }
        val segs = uri.rawPath.split('/').filter { it.isNotEmpty() }
        if (segs.firstOrNull() != "api") throw LocalApiException(404, "Not found")
        val route = segs.drop(1).map { URLDecoder.decode(it, "UTF-8") }
        val q = parseQuery(uri.rawQuery)
        val body = bodyJson?.takeIf { it.isNotBlank() }?.let {
            runCatching { FolioJson.parseToJsonElement(it).jsonObject }.getOrNull()
        } ?: JsonObject(emptyMap())
        val m = method.uppercase()

        fun match(verb: String, pattern: String): List<String>? {
            if (verb != m) return null
            val pat = pattern.split('/').filter { it.isNotEmpty() }
            if (pat.size != route.size) return null
            val params = mutableListOf<String>()
            for (i in pat.indices) {
                if (pat[i].startsWith(":")) params.add(route[i])
                else if (pat[i] != route[i]) return null
            }
            return params
        }

        if (match("GET", "auth") != null) return FolioJson.encodeToString(AuthInfo(required = false, ok = true))

        // Sources
        if (match("GET", "sources") != null) return FolioJson.encodeToString(sourcesList())
        if (match("POST", "sources") != null) return FolioJson.encodeToString(saveSource(null, body))
        match("PUT", "sources/:id")?.let { (id) -> return FolioJson.encodeToString(saveSource(id.toIntOrNull(), body)) }
        match("DELETE", "sources/:id")?.let { (id) ->
            deleteSource(id.toIntOrNull() ?: 0)
            return FolioJson.encodeToString(OkResponse(true))
        }
        if (match("POST", "sources/test") != null) {
            testSource(body)
            return FolioJson.encodeToString(OkResponse(true))
        }
        match("GET", "sources/:id/feed")?.let { (id) ->
            return FolioJson.encodeToString(fetchFeed(id.toIntOrNull() ?: 0, q["url"], q["refresh"] == "1"))
        }

        // Discovery
        if (match("GET", "recent") != null) {
            val limit = q["limit"]?.toIntOrNull() ?: 30
            return FolioJson.encodeToString(recentAdded(limit, q["refresh"] == "1"))
        }
        if (match("GET", "search") != null) {
            return FolioJson.encodeToString(search(q["q"].orEmpty()))
        }

        // Books
        if (match("POST", "books") != null) return FolioJson.encodeToString(addBook(body))
        if (match("GET", "books") != null) return FolioJson.encodeToString(listBooks(q["status"] ?: "reading"))
        match("GET", "books/:id")?.let { (id) -> return FolioJson.encodeToString(getBook(id)) }
        match("DELETE", "books/:id/file")?.let { (id) ->
            removeFiles(id)
            return FolioJson.encodeToString(OkResponse(true))
        }
        match("DELETE", "books/:id")?.let { (id) ->
            removeFiles(id)
            store.mutate { st ->
                st.books[id]?.let {
                    it.deleted = true
                    it.updatedAt = System.currentTimeMillis().toDouble()
                }
            }
            return FolioJson.encodeToString(OkResponse(true))
        }
        match("PUT", "books/:id/progress")?.let { (id) ->
            saveProgress(id, body)
            return FolioJson.encodeToString(OkResponse(true))
        }
        match("POST", "books/:id/finished")?.let { (id) ->
            val on = body["finished"]?.jsonPrimitive?.booleanOrNull != false
            return FolioJson.encodeToString(setFlag(id, finished = true, on = on))
        }
        match("POST", "books/:id/archive")?.let { (id) ->
            val on = body["archived"]?.jsonPrimitive?.booleanOrNull != false
            return FolioJson.encodeToString(setFlag(id, finished = false, on = on))
        }
        match("GET", "books/:id/pages")?.let { (id) -> return FolioJson.encodeToString(comicPages(id)) }
        match("GET", "books/:id/tracks")?.let { (id) -> return FolioJson.encodeToString(audioTracks(id)) }

        // Annotations
        match("GET", "books/:id/annotations")?.let { (id) -> return FolioJson.encodeToString(listAnnotations(id)) }
        match("POST", "books/:id/annotations")?.let { (id) -> return FolioJson.encodeToString(saveAnnotation(id, body)) }
        match("DELETE", "annotations/:id")?.let { (id) ->
            store.mutate { st ->
                st.annotations[id]?.let {
                    it.deleted = true
                    it.updatedAt = System.currentTimeMillis().toDouble()
                }
            }
            return FolioJson.encodeToString(OkResponse(true))
        }

        // Sessions & stats
        if (match("POST", "sessions") != null) {
            saveSession(body)
            return FolioJson.encodeToString(OkResponse(true))
        }
        if (match("GET", "stats") != null) {
            val stats = store.read { LocalStats.compute(it, q["today"]) }
            return FolioJson.encodeToString(stats)
        }

        // AI & Dictionary
        match("POST", "books/:id/recap")?.let { (id) -> return FolioJson.encodeToString(JobRef(startRecap(id, body))) }
        match("POST", "books/:id/characters")?.let { (id) -> return FolioJson.encodeToString(JobRef(startCharacters(id, body))) }
        match("GET", "recap/:job")?.let { (jobId) ->
            val job = jobs[jobId] ?: throw LocalApiException(404, "Recap job expired")
            return FolioJson.encodeToString(job)
        }
        if (match("GET", "define") != null) {
            val settings = store.read { it.settings }
            return FolioJson.encodeToString(LocalAi.defineWord(q["word"].orEmpty(), q["context"].orEmpty(), settings, secrets))
        }

        // Settings
        if (match("GET", "settings") != null) return FolioJson.encodeToString(publicSettings())
        if (match("PUT", "settings") != null) {
            saveSettings(body)
            return FolioJson.encodeToString(publicSettings())
        }

        throw LocalApiException(404, "This feature requires a Folio server")
    }

    suspend fun data(path: String): ByteArray {
        val uri = runCatching { URI("folio-local://device" + if (path.startsWith("/")) path else "/$path") }
            .getOrElse { throw LocalApiException(400, "Bad request") }
        val segs = uri.rawPath.split('/').filter { it.isNotEmpty() }
        if (uri.rawPath == "/api/img") {
            val q = parseQuery(uri.rawQuery)
            val sid = q["s"]?.toIntOrNull() ?: 0
            val u = q["u"].orEmpty()
            return fetchImage(sid, u)
        }
        if (segs.size == 5 && segs[1] == "books" && segs[3] == "pages") {
            val bookId = URLDecoder.decode(segs[2], "UTF-8")
            val name = URLDecoder.decode(segs[4], "UTF-8")
            val dir = pagesDir(bookId).canonicalFile
            val target = File(dir, name).canonicalFile
            if (target.parentFile != dir || !target.exists()) throw LocalApiException(404, "Page not found")
            return withContext(Dispatchers.IO) { target.readBytes() }
        }
        throw LocalApiException(404, "Not found")
    }

    suspend fun downloadBook(bookId: String, dest: File, onProgress: (Double) -> Unit) = withContext(Dispatchers.IO) {
        val book = store.book(bookId) ?: throw LocalApiException(404, "Book not found")
        if (book.format == "cbr") throw LocalApiException(400, "CBR comics require a Folio server; convert to CBZ for on-device reading.")
        val sid = book.sourceId ?: throw LocalApiException(400, "No library linked to this book")
        val src = store.source(sid) ?: throw LocalApiException(404, "Library not found")
        val r = ref(src)
        val targetUrl = book.acqHref
        if (!isValidHttpUrl(targetUrl)) throw LocalApiException(400, "Invalid download URL")

        val tmp = File(dest.parentFile, "${dest.name}.tmp")
        try {
            OpdsClient.http.newCall(OpdsClient.authorizedRequest(r, targetUrl)).execute().use { res ->
                if (!res.isSuccessful) throw LocalApiException(res.code, "Couldn't download book (HTTP ${res.code})")
                val body = res.body ?: throw LocalApiException(500, "Empty response")
                val total = body.contentLength()
                var written = 0L
                body.byteStream().use { input ->
                    FileOutputStream(tmp).use { out ->
                        val buf = ByteArray(16 * 1024)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            out.write(buf, 0, n)
                            written += n
                            if (total > 0) onProgress((written.toDouble() / total.toDouble()).coerceIn(0.0, 0.99))
                        }
                    }
                }
            }
            if (dest.exists()) dest.delete()
            if (!tmp.renameTo(dest)) {
                tmp.copyTo(dest, overwrite = true)
                tmp.delete()
            }
            onProgress(1.0)
        } catch (t: Throwable) {
            tmp.delete()
            throw t
        }
    }

    // MARK: - Sources

    private suspend fun sourcesList(): List<Source> = store.activeSources().map { s ->
        val cached = feedInfoCache[s.id]
        val shortcuts = cached?.root?.entries
            ?.filter { !it.isBook && !it.href.isNullOrBlank() }
            ?.take(6)
            ?.map { Shortcut(it.title, it.href!!) }
        publicSource(s, shortcuts = shortcuts)
    }

    private fun saveSource(id: Int?, body: JsonObject): Source {
        val name = body["name"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        val type = body["type"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty().ifBlank { "opds" }
        val url = body["url"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        val username = body["username"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        val password = body["password"]?.jsonPrimitive?.contentOrNull
        val recentUrl = body["recentUrl"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        val color = body["color"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty().ifBlank { "#EAA53C" }

        if (name.isEmpty()) throw LocalApiException(400, "Library name is required")
        if (!isValidHttpUrl(url)) throw LocalApiException(400, "Enter a valid http:// or https:// URL")
        if (recentUrl.isNotEmpty() && !isValidHttpUrl(recentUrl)) {
            throw LocalApiException(400, "Recent feed URL must start with http:// or https://")
        }

        val saved = store.mutate { st ->
            val targetId = id ?: st.nextSourceId.also { st.nextSourceId = it + 1 }
            val existing = st.sources[targetId.toString()]
            val src = LSource(
                id = targetId,
                name = name,
                type = type,
                url = url,
                username = username,
                recentUrl = recentUrl,
                color = color,
                sort = existing?.sort ?: targetId,
                deleted = false,
                updatedAt = System.currentTimeMillis().toDouble(),
            )
            st.sources[targetId.toString()] = src
            src
        }
        if (password != null && password != SecretStore.MASK) {
            secrets.set(SecretStore.sourceKey(saved.id), password)
        }
        feedInfoCache.remove(saved.id)
        recentCache = null
        return publicSource(saved)
    }

    private fun deleteSource(id: Int) {
        store.mutate { st ->
            st.sources[id.toString()]?.let {
                it.deleted = true
                it.updatedAt = System.currentTimeMillis().toDouble()
            }
        }
        secrets.delete(SecretStore.sourceKey(id))
        feedInfoCache.remove(id)
        recentCache = null
    }

    private suspend fun testSource(body: JsonObject) {
        val url = body["url"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        val type = body["type"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty().ifBlank { "opds" }
        val username = body["username"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        var password = body["password"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val existingId = body["id"]?.jsonPrimitive?.intOrNull
        if (password == SecretStore.MASK && existingId != null) {
            password = secrets.get(SecretStore.sourceKey(existingId))
        }
        if (!isValidHttpUrl(url)) throw LocalApiException(400, "Enter a valid http:// or https:// URL")
        val ref = LibraryRef(id = existingId ?: 0, type = type, url = url, username = username, password = password)
        OpdsClient.fetchFeed(ref, url)
    }

    private suspend fun fetchFeed(sourceId: Int, url: String?, refresh: Boolean): Feed {
        val src = store.source(sourceId) ?: throw LocalApiException(404, "Library not found")
        val target = url?.takeIf { it.isNotBlank() } ?: src.url
        val parsed = if (target == src.url) infoFor(src, force = refresh).root else OpdsClient.fetchFeed(ref(src), target)
        return Feed(
            title = parsed.title.ifBlank { src.name },
            entries = decorate(src.id, parsed.entries),
            groups = parsed.groups.takeIf { it.isNotEmpty() }?.map { g -> g.copy(entries = decorate(src.id, g.entries)) },
            links = parsed.links,
            url = parsed.url,
        )
    }

    private suspend fun recentAdded(limit: Int, refresh: Boolean): RecentResponse {
        val cached = recentCache
        if (cached != null && !refresh && (System.currentTimeMillis() - cached.atMs) < 5 * 60_000L) {
            return RecentResponse(items = cached.items.take(limit), errors = cached.errors.takeIf { it.isNotEmpty() })
        }
        val items = mutableListOf<Entry>()
        val errors = mutableListOf<RecentError>()
        for (src in store.activeSources()) {
            runCatching {
                val info = infoFor(src, force = refresh)
                val feed = if (info.recentUrl == src.url) info.root else OpdsClient.fetchFeed(ref(src), info.recentUrl)
                val books = decorate(src.id, feed.entries.filter { it.isBook }).map { it.copy(sourceName = src.name) }
                items.addAll(books)
            }.onFailure { e ->
                errors.add(RecentError(source = src.name, error = e.message ?: "Failed to load"))
            }
        }
        val sorted = items.sortedByDescending { parseDateMs(it.updated) }
        recentCache = RecentCache(System.currentTimeMillis(), sorted, errors)
        return RecentResponse(items = sorted.take(limit), errors = errors.takeIf { it.isNotEmpty() })
    }

    private suspend fun search(query: String): SearchResponse {
        val q = query.trim()
        if (q.isEmpty()) return SearchResponse(emptyList())
        val results = store.activeSources().map { src ->
            runCatching {
                val info = infoFor(src)
                val entries = decorate(src.id, OpdsClient.searchSource(ref(src), q, info.searchTemplate))
                SearchResult(source = publicSource(src), entries = entries)
            }.getOrElse { e ->
                SearchResult(source = publicSource(src), entries = emptyList(), error = e.message ?: "Search failed")
            }
        }
        return SearchResponse(results)
    }

    // MARK: - Books, Progress, Annotations, Sessions

    private fun addBook(body: JsonObject): Book {
        val sourceId = body["sourceId"]?.jsonPrimitive?.intOrNull
        val acqs = body["acquisitions"]?.jsonArray?.mapNotNull { el ->
            val o = el.jsonObject
            val href = o["href"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
            Acquisition(
                href = href,
                type = o["type"]?.jsonPrimitive?.contentOrNull,
                format = o["format"]?.jsonPrimitive?.contentOrNull,
            )
        }.orEmpty()
        val best = OpdsClient.bestAcquisition(acqs)
        val acqHref = body["acqHref"]?.jsonPrimitive?.contentOrNull ?: best?.href ?: throw LocalApiException(400, "Missing book file URL")
        val format = body["format"]?.jsonPrimitive?.contentOrNull ?: best?.format ?: OpdsClient.formatFrom(best?.type, acqHref) ?: "epub"
        val id = OpdsClient.bookId(sourceId ?: 0, acqHref)
        val title = body["title"]?.jsonPrimitive?.contentOrNull?.ifBlank { "Untitled" } ?: "Untitled"
        val authors = body["authors"]?.let { el ->
            when (el) {
                is kotlinx.serialization.json.JsonArray -> el.mapNotNull { it.jsonPrimitive.contentOrNull }.joinToString(", ")
                else -> el.jsonPrimitive.contentOrNull ?: ""
            }
        } ?: ""

        val saved = store.mutate { st ->
            val existing = st.books[id]
            val now = System.currentTimeMillis().toDouble()
            val book = existing?.apply {
                deleted = false
                if (this.title.isBlank()) this.title = title
                if (this.authors.isBlank()) this.authors = authors
                if (this.cover.isBlank()) this.cover = body["cover"]?.jsonPrimitive?.contentOrNull ?: ""
                if (this.absId.isBlank()) this.absId = body["absId"]?.jsonPrimitive?.contentOrNull ?: ""
                lastOpened = now
                archivedAt = 0.0
                updatedAt = now
            } ?: LBook(
                id = id,
                sourceId = sourceId,
                title = title,
                authors = authors,
                series = body["series"]?.jsonPrimitive?.contentOrNull ?: "",
                seriesIndex = body["seriesIndex"]?.jsonPrimitive?.contentOrNull ?: "",
                summary = body["summary"]?.jsonPrimitive?.contentOrNull ?: "",
                cover = body["cover"]?.jsonPrimitive?.contentOrNull ?: "",
                acqHref = acqHref,
                acqType = best?.type ?: "",
                format = format,
                absId = body["absId"]?.jsonPrimitive?.contentOrNull ?: "",
                addedAt = now,
                lastOpened = now,
                updatedAt = now,
            )
            st.books[id] = book
            book
        }
        return toPublicBook(saved)
    }

    private fun listBooks(status: String): List<Book> {
        val books = store.activeBooks()
        val filtered = when (status) {
            "finished" -> books.filter { it.finishedAt > 0.0 && it.archivedAt == 0.0 }.sortedByDescending { it.finishedAt }
            "archived" -> books.filter { it.archivedAt > 0.0 }.sortedByDescending { it.archivedAt }
            "all" -> books.sortedByDescending { it.lastOpened }
            else -> books.filter { it.finishedAt == 0.0 && it.archivedAt == 0.0 }.sortedByDescending { it.lastOpened }
        }
        return filtered.map(::toPublicBook)
    }

    private fun getBook(id: String): Book {
        val book = store.book(id) ?: throw LocalApiException(404, "Book not found")
        return toPublicBook(book)
    }

    private fun removeFiles(bookId: String) {
        for (ext in listOf("epub", "pdf", "cbz", "cbr", "m4b", "mp3", "audio")) {
            File(booksDir, "$bookId.$ext").delete()
        }
        File(cacheDir, "loc-$bookId.json").delete()
        pagesDir(bookId).deleteRecursively()
    }

    private suspend fun saveProgress(bookId: String, body: JsonObject) {
        val locator = body["locator"]?.jsonPrimitive?.contentOrNull ?: ""
        val percent = (body["percent"]?.jsonPrimitive?.doubleOrNull ?: 0.0).coerceIn(0.0, 1.0)
        val chapterIndex = body["chapterIndex"]?.jsonPrimitive?.intOrNull ?: 0
        val chapterTitle = body["chapterTitle"]?.jsonPrimitive?.contentOrNull ?: ""
        val chapterFraction = body["chapterFraction"]?.jsonPrimitive?.doubleOrNull ?: 0.0
        val now = body["updatedAt"]?.jsonPrimitive?.doubleOrNull ?: System.currentTimeMillis().toDouble()

        val book = store.mutate { st ->
            val b = st.books[bookId] ?: throw LocalApiException(404, "Book not found")
            b.lastOpened = maxOf(b.lastOpened, now)
            if (percent >= 0.99 && b.finishedAt == 0.0) b.finishedAt = now
            b.updatedAt = now
            st.progress[bookId] = LProgress(
                locator = locator,
                percent = percent,
                chapterIndex = chapterIndex,
                chapterTitle = chapterTitle,
                chapterFraction = chapterFraction,
                updatedAt = now,
            )
            b
        }

        // Two-way Audiobookshelf progress sync
        val sid = book.sourceId
        if (book.absId.isNotBlank() && sid != null) {
            val src = store.source(sid)
            if (src != null && src.type == "audiobookshelf") {
                val timeSec = if (book.format == "audio") locator.toDoubleOrNull() else null
                OpdsClient.syncAbsProgress(
                    ref = ref(src),
                    absId = book.absId,
                    percent = percent,
                    locator = locator,
                    currentTime = timeSec,
                    isFinished = book.finishedAt > 0.0,
                )
            }
        }
    }

    private fun setFlag(bookId: String, finished: Boolean, on: Boolean): Book {
        val now = System.currentTimeMillis().toDouble()
        val updated = store.mutate { st ->
            val b = st.books[bookId] ?: throw LocalApiException(404, "Book not found")
            if (finished) b.finishedAt = if (on) now else 0.0
            else b.archivedAt = if (on) now else 0.0
            b.updatedAt = now
            b
        }
        return toPublicBook(updated)
    }

    private suspend fun comicPages(bookId: String): PagesResponse = withContext(Dispatchers.IO) {
        val book = store.book(bookId) ?: throw LocalApiException(404, "Book not found")
        if (book.format == "cbr") {
            throw LocalApiException(400, "CBR comics require a Folio server; convert to CBZ for on-device reading.")
        }
        val file = bookFile(bookId, book.format)
        if (!file.exists()) downloadBook(bookId, file) {}

        val dir = pagesDir(bookId)
        val existing = dir.listFiles()?.filter { it.isFile }?.sortedBy { it.name }.orEmpty()
        val imageNames = if (existing.isNotEmpty()) {
            existing.map { it.name }
        } else {
            val tmp = File(cacheDir, "pages/${bookId}.tmp-${UUID.randomUUID()}")
            tmp.mkdirs()
            try {
                val allowedExts = setOf("jpg", "jpeg", "png", "webp", "gif")
                var totalBytes = 0L
                val maxTotalBytes = 256L * 1024L * 1024L
                ZipFile(file).use { zip ->
                    val entries = zip.entries().asSequence()
                        .filter { !it.isDirectory && !it.name.contains("__MACOSX") }
                        .filter { it.name.substringAfterLast('.', "").lowercase() in allowedExts }
                        .sortedBy { it.name.lowercase() }
                        .toList()
                    entries.forEachIndexed { idx, entry ->
                        val ext = entry.name.substringAfterLast('.', "jpg").lowercase()
                        val outName = "%04d.%s".format(idx + 1, ext)
                        val outFile = File(tmp, outName)
                        zip.getInputStream(entry).use { inp ->
                            FileOutputStream(outFile).use { out ->
                                val buf = ByteArray(16 * 1024)
                                while (true) {
                                    val n = inp.read(buf)
                                    if (n < 0) break
                                    totalBytes += n
                                    if (totalBytes > maxTotalBytes) {
                                        throw LocalApiException(413, "Comic archive exceeds 256 MB safety limit")
                                    }
                                    out.write(buf, 0, n)
                                }
                            }
                        }
                    }
                }
                dir.deleteRecursively()
                dir.parentFile?.mkdirs()
                if (!tmp.renameTo(dir)) {
                    tmp.copyRecursively(dir, overwrite = true)
                    tmp.deleteRecursively()
                }
            } catch (t: Throwable) {
                tmp.deleteRecursively()
                throw t
            }
            dir.listFiles()?.filter { it.isFile }?.sortedBy { it.name }?.map { it.name }.orEmpty()
        }

        val pages = imageNames.mapIndexed { idx, name ->
            ComicPage(index = idx, name = name, url = "/api/books/$bookId/pages/${URLEncoder.encode(name, "UTF-8")}")
        }
        PagesResponse(count = pages.size, pages = pages)
    }

    private suspend fun audioTracks(bookId: String): TracksResponse {
        val book = store.book(bookId) ?: throw LocalApiException(404, "Book not found")
        val sid = book.sourceId
        if (book.absId.isNotBlank() && sid != null) {
            val src = store.source(sid)
            if (src != null && src.type == "audiobookshelf") {
                return TracksResponse(OpdsClient.fetchAbsTracks(ref(src), book.absId))
            }
        }
        return TracksResponse(
            listOf(Track(index = 0, duration = 0.0, startOffset = 0.0, url = book.acqHref))
        )
    }

    private fun listAnnotations(bookId: String): List<Annotation> = store.read { st ->
        st.annotations.values
            .filter { !it.deleted && it.bookId == bookId }
            .sortedByDescending { it.createdAt }
            .map {
                Annotation(
                    id = it.id,
                    kind = it.kind,
                    locator = it.locator,
                    text = it.text,
                    note = it.note.takeIf { n -> n.isNotBlank() },
                    color = it.color,
                    chapterTitle = it.chapterTitle.takeIf { c -> c.isNotBlank() },
                    createdAt = it.createdAt,
                )
            }
    }

    private fun saveAnnotation(bookId: String, body: JsonObject): Annotation {
        val id = body["id"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: UUID.randomUUID().toString()
        val now = body["createdAt"]?.jsonPrimitive?.doubleOrNull ?: System.currentTimeMillis().toDouble()
        val saved = store.mutate { st ->
            val existing = st.annotations[id]
            val ann = LAnnotation(
                id = id,
                bookId = bookId,
                kind = body["kind"]?.jsonPrimitive?.contentOrNull ?: existing?.kind ?: "highlight",
                locator = body["locator"]?.jsonPrimitive?.contentOrNull ?: existing?.locator ?: "",
                text = body["text"]?.jsonPrimitive?.contentOrNull ?: existing?.text ?: "",
                note = body["note"]?.jsonPrimitive?.contentOrNull ?: existing?.note ?: "",
                color = body["color"]?.jsonPrimitive?.contentOrNull ?: existing?.color ?: "amber",
                chapterTitle = body["chapterTitle"]?.jsonPrimitive?.contentOrNull ?: existing?.chapterTitle ?: "",
                createdAt = existing?.createdAt ?: now,
                deleted = false,
                updatedAt = System.currentTimeMillis().toDouble(),
            )
            st.annotations[id] = ann
            ann
        }
        return Annotation(
            id = saved.id,
            kind = saved.kind,
            locator = saved.locator,
            text = saved.text,
            note = saved.note.takeIf { it.isNotBlank() },
            color = saved.color,
            chapterTitle = saved.chapterTitle.takeIf { it.isNotBlank() },
            createdAt = saved.createdAt,
        )
    }

    private fun saveSession(body: JsonObject) {
        val bookId = body["bookId"]?.jsonPrimitive?.contentOrNull ?: return
        val seconds = body["seconds"]?.jsonPrimitive?.intOrNull ?: 0
        if (seconds < 10) return
        val day = body["day"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: todayKey()
        val session = LSession(
            id = UUID.randomUUID().toString(),
            bookId = bookId,
            day = day,
            startedAt = body["startedAt"]?.jsonPrimitive?.doubleOrNull ?: System.currentTimeMillis().toDouble(),
            seconds = seconds,
            pages = body["pages"]?.jsonPrimitive?.intOrNull ?: 0,
            percentStart = body["percentStart"]?.jsonPrimitive?.doubleOrNull ?: 0.0,
            percentEnd = body["percentEnd"]?.jsonPrimitive?.doubleOrNull ?: 0.0,
            mode = body["mode"]?.jsonPrimitive?.contentOrNull ?: "read",
        )
        store.mutate { st -> st.sessions[session.id] = session }
    }

    private suspend fun fetchImage(sourceId: Int, url: String): ByteArray = withContext(Dispatchers.IO) {
        if (!isValidHttpUrl(url)) throw LocalApiException(400, "Invalid image URL")
        val key = sha256Hex("$sourceId:$url")
        val cached = File(imgCacheDir(), key)
        if (cached.exists() && cached.length() > 0L) return@withContext cached.readBytes()
        val src = store.source(sourceId)
        val bytes = if (src != null) {
            OpdsClient.fetchBytes(ref(src), url).first
        } else {
            OpdsClient.fetchBytes(LibraryRef(0, "opds", url), url).first
        }
        if (bytes.isNotEmpty()) runCatching { cached.writeBytes(bytes) }
        bytes
    }

    // MARK: - AI Jobs

    private fun pruneJobs() {
        if (jobs.size > 30) {
            jobs.keys.take(jobs.size - 20).forEach { jobs.remove(it) }
        }
    }

    private fun startRecap(bookId: String, body: JsonObject): String {
        pruneJobs()
        val jobId = UUID.randomUUID().toString()
        jobs[jobId] = RecapJob(status = "running", stage = "Reading chapters up to your place…")
        val book = store.book(bookId) ?: throw LocalApiException(404, "Book not found")
        val pct = body["percent"]?.jsonPrimitive?.doubleOrNull ?: store.read { it.progress[bookId]?.percent ?: 0.2 }
        val settings = store.read { it.settings }
        scope.launch {
            runCatching {
                val text = LocalAi.extractEpubTextUpTo(bookFile(bookId, book.format), pct)
                if (text.isBlank()) throw LocalApiException(400, "Open and download this EPUB first to generate a recap.")
                val prompt = "Book: ${book.title} by ${book.authors}\n\nText read so far:\n$text\n\nWrite a concise, spoiler-free 'Story so far' recap covering only what happens in the text above."
                val result = LocalAi.complete(settings, secrets, "You write concise, spoiler-free book recaps.", prompt)
                jobs[jobId] = RecapJob(status = "done", result = result)
            }.onFailure { e ->
                jobs[jobId] = RecapJob(status = "error", error = e.message ?: "Recap failed")
            }
        }
        return jobId
    }

    private fun startCharacters(bookId: String, body: JsonObject): String {
        pruneJobs()
        val jobId = UUID.randomUUID().toString()
        jobs[jobId] = RecapJob(status = "running", stage = "Finding characters you've met…")
        val book = store.book(bookId) ?: throw LocalApiException(404, "Book not found")
        val pct = body["percent"]?.jsonPrimitive?.doubleOrNull ?: store.read { it.progress[bookId]?.percent ?: 0.2 }
        val settings = store.read { it.settings }
        scope.launch {
            runCatching {
                val text = LocalAi.extractEpubTextUpTo(bookFile(bookId, book.format), pct)
                if (text.isBlank()) throw LocalApiException(400, "Open and download this EPUB first.")
                val prompt = "Book: ${book.title}\n\nText read so far:\n$text\n\nReturn a JSON array of characters met so far: [{\"name\":\"\",\"aka\":\"\",\"role\":\"\",\"description\":\"\",\"fromEarlierBook\":false}]. Return only JSON."
                val raw = LocalAi.complete(settings, secrets, "You extract spoiler-free character lists as strict JSON.", prompt)
                val cleaned = raw.trim().removePrefix("```json").removePrefix("```").removeSuffix("```").trim()
                jobs[jobId] = RecapJob(status = "done", result = cleaned)
            }.onFailure { e ->
                jobs[jobId] = RecapJob(status = "error", error = e.message ?: "Character scan failed")
            }
        }
        return jobId
    }

    // MARK: - Settings

    private fun publicSettings(): ServerSettings = store.read { st ->
        val s = st.settings
        ServerSettings(
            dailyGoalMinutes = s.dailyGoalMinutes,
            yearlyGoalBooks = s.yearlyGoalBooks,
            recapMode = s.recapMode,
            recapMinBreakHours = s.recapMinBreakHours,
            aiReady = LocalAi.isReady(s, secrets),
            recapMinPercent = s.recapMinPercent,
            ai = AISettings(
                provider = s.aiProvider,
                geminiKey = if (secrets.get(SecretStore.GEMINI_KEY).isNotBlank()) SecretStore.MASK else "",
                geminiModel = s.geminiModel,
                ollamaUrl = s.ollamaUrl,
                ollamaModel = s.ollamaModel,
                openaiBase = s.openaiBase,
                openaiKey = if (secrets.get(SecretStore.OPENAI_KEY).isNotBlank()) SecretStore.MASK else "",
                openaiModel = s.openaiModel,
            ),
        )
    }

    private fun saveSettings(body: JsonObject) {
        store.mutate { st ->
            val s = st.settings
            body["dailyGoalMinutes"]?.jsonPrimitive?.intOrNull?.let { s.dailyGoalMinutes = it.coerceIn(5, 600) }
            body["yearlyGoalBooks"]?.jsonPrimitive?.intOrNull?.let { s.yearlyGoalBooks = it.coerceIn(1, 500) }
            body["recapMode"]?.jsonPrimitive?.contentOrNull?.let { s.recapMode = it }
            body["recapMinBreakHours"]?.jsonPrimitive?.doubleOrNull?.let { s.recapMinBreakHours = it }
            body["ai"]?.jsonObject?.let { ai ->
                ai["provider"]?.jsonPrimitive?.contentOrNull?.let { s.aiProvider = it }
                ai["geminiModel"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }?.let { s.geminiModel = it }
                ai["ollamaUrl"]?.jsonPrimitive?.contentOrNull?.let { s.ollamaUrl = it }
                ai["ollamaModel"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }?.let { s.ollamaModel = it }
                ai["openaiBase"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }?.let { s.openaiBase = it }
                ai["openaiModel"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }?.let { s.openaiModel = it }
                ai["geminiKey"]?.jsonPrimitive?.contentOrNull?.let { k ->
                    if (k != SecretStore.MASK) secrets.set(SecretStore.GEMINI_KEY, k)
                }
                ai["openaiKey"]?.jsonPrimitive?.contentOrNull?.let { k ->
                    if (k != SecretStore.MASK) secrets.set(SecretStore.OPENAI_KEY, k)
                }
            }
            s.updatedAt = System.currentTimeMillis().toDouble()
        }
    }

    // MARK: - Server -> On-Device Reverse Handoff

    fun importFromServer(export: ServerExport): ImportReport {
        val sourceIdMap = mutableMapOf<Int, Int>()
        val bookIdMap = mutableMapOf<String, Pair<String, String>>()
        var sourcesAdded = 0
        var booksImported = 0
        var sessionsImported = 0
        var annotationsImported = 0
        val now = System.currentTimeMillis().toDouble()

        store.mutate { st ->
            val existingByKey = st.sources.values.filter { !it.deleted }
                .associateBy { "${it.type}|${normalizeLibraryUrl(it.url)}" }
                .toMutableMap()

            for (src in export.sources) {
                val key = "${src.type}|${normalizeLibraryUrl(src.url)}"
                val existing = existingByKey[key]
                if (existing != null) {
                    sourceIdMap[src.id] = existing.id
                    if (!src.password.isNullOrBlank() && secrets.get(SecretStore.sourceKey(existing.id)).isBlank()) {
                        secrets.set(SecretStore.sourceKey(existing.id), src.password)
                    }
                } else {
                    val newId = st.nextSourceId
                    st.nextSourceId = newId + 1
                    val created = LSource(
                        id = newId,
                        name = src.name,
                        type = src.type,
                        url = src.url,
                        username = src.username.orEmpty(),
                        recentUrl = src.recentUrl.orEmpty(),
                        color = src.color ?: "#EAA53C",
                        sort = src.sort ?: newId,
                        deleted = false,
                        updatedAt = now,
                    )
                    st.sources[newId.toString()] = created
                    existingByKey[key] = created
                    sourceIdMap[src.id] = newId
                    if (!src.password.isNullOrBlank()) {
                        secrets.set(SecretStore.sourceKey(newId), src.password)
                    }
                    sourcesAdded++
                }
            }

            for (b in export.books) {
                val mappedSid = b.sourceId?.let { sourceIdMap[it] }
                val newBookId = OpdsClient.bookId(mappedSid ?: 0, b.acqHref)
                val fmt = b.format?.takeIf { it.isNotBlank() } ?: "epub"
                bookIdMap[b.id] = newBookId to fmt

                val existing = st.books[newBookId]
                val incomingOpened = b.lastOpened ?: 0.0
                val incomingFinished = b.finishedAt ?: 0.0
                val incomingArchived = b.archivedAt ?: 0.0
                if (existing == null || existing.deleted) {
                    st.books[newBookId] = LBook(
                        id = newBookId,
                        sourceId = mappedSid,
                        title = b.title,
                        authors = b.authors.orEmpty(),
                        series = b.series.orEmpty(),
                        seriesIndex = b.seriesIndex.orEmpty(),
                        summary = b.summary.orEmpty(),
                        cover = b.cover.orEmpty(),
                        acqHref = b.acqHref,
                        acqType = b.acqType.orEmpty(),
                        format = fmt,
                        absId = b.absId.orEmpty(),
                        addedAt = b.addedAt ?: now,
                        lastOpened = incomingOpened,
                        finishedAt = incomingFinished,
                        archivedAt = incomingArchived,
                        deleted = false,
                        updatedAt = now,
                    )
                    booksImported++
                } else {
                    existing.lastOpened = maxOf(existing.lastOpened, incomingOpened)
                    if (incomingFinished > 0.0 && existing.finishedAt == 0.0) existing.finishedAt = incomingFinished
                    if (incomingArchived > 0.0 && existing.archivedAt == 0.0) existing.archivedAt = incomingArchived
                    existing.updatedAt = now
                }

                val incomingProgAt = b.progressAt ?: 0.0
                val existingProg = st.progress[newBookId]
                if ((b.percent ?: 0.0) > 0.0 || !b.locator.isNullOrBlank()) {
                    if (existingProg == null || incomingProgAt > existingProg.updatedAt) {
                        st.progress[newBookId] = LProgress(
                            locator = b.locator.orEmpty(),
                            percent = b.percent ?: 0.0,
                            chapterIndex = b.chapterIndex ?: 0,
                            chapterTitle = b.chapterTitle.orEmpty(),
                            chapterFraction = b.chapterFraction ?: 0.0,
                            updatedAt = incomingProgAt.takeIf { it > 0.0 } ?: now,
                        )
                    }
                }
            }

            for (s in export.sessions) {
                val mappedBookId = bookIdMap[s.bookId]?.first ?: continue
                if (!st.sessions.containsKey(s.id)) {
                    st.sessions[s.id] = LSession(
                        id = s.id,
                        bookId = mappedBookId,
                        day = s.day,
                        startedAt = s.startedAt ?: now,
                        seconds = s.seconds ?: 0,
                        pages = s.pages ?: 0,
                        percentStart = s.percentStart ?: 0.0,
                        percentEnd = s.percentEnd ?: 0.0,
                        mode = s.mode ?: "read",
                    )
                    sessionsImported++
                }
            }

            for (a in export.annotations) {
                val mappedBookId = bookIdMap[a.bookId]?.first ?: continue
                if (!st.annotations.containsKey(a.id)) {
                    st.annotations[a.id] = LAnnotation(
                        id = a.id,
                        bookId = mappedBookId,
                        kind = a.kind,
                        locator = a.locator,
                        text = a.text.orEmpty(),
                        note = a.note.orEmpty(),
                        color = a.color ?: "amber",
                        chapterTitle = a.chapterTitle.orEmpty(),
                        createdAt = a.createdAt ?: now,
                        deleted = false,
                        updatedAt = now,
                    )
                    annotationsImported++
                }
            }

            export.settings?.let { srv ->
                if (st.settings.updatedAt == 0.0) {
                    st.settings.dailyGoalMinutes = srv.dailyGoalMinutes
                    st.settings.yearlyGoalBooks = srv.yearlyGoalBooks
                    st.settings.recapMode = srv.recapMode
                    st.settings.recapMinBreakHours = srv.recapMinBreakHours
                    st.settings.updatedAt = now
                }
            }
        }

        feedInfoCache.clear()
        recentCache = null
        return ImportReport(sourcesAdded, booksImported, sessionsImported, annotationsImported, bookIdMap)
    }

    private fun parseQuery(raw: String?): Map<String, String> {
        if (raw.isNullOrBlank()) return emptyMap()
        return raw.split('&').mapNotNull { pair ->
            val idx = pair.indexOf('=')
            if (idx < 0) URLDecoder.decode(pair, "UTF-8") to ""
            else URLDecoder.decode(pair.substring(0, idx), "UTF-8") to URLDecoder.decode(pair.substring(idx + 1), "UTF-8")
        }.toMap()
    }
}
