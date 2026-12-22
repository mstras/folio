package com.strasserco.folio.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Credentials
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.w3c.dom.Element
import org.w3c.dom.Node
import java.io.ByteArrayInputStream
import java.net.URI
import java.net.URLEncoder
import java.util.concurrent.TimeUnit
import javax.xml.parsers.DocumentBuilderFactory

data class LibraryRef(
    val id: Int,
    val type: String,
    val url: String,
    val username: String = "",
    val password: String = "",
    val recentUrl: String = "",
)

data class ParsedFeed(
    val title: String,
    val entries: List<Entry>,
    val groups: List<FeedGroup> = emptyList(),
    val links: FeedLinks = FeedLinks(),
    val url: String,
)

class LocalApiException(val statusCode: Int, override val message: String) : Exception(message)

object OpdsClient {
    val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(25, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    fun resolveUrl(base: String, href: String): String {
        val trimmed = href.trim()
        if (trimmed.isEmpty()) return base
        if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) return trimmed
        return runCatching { URI(base).resolve(trimmed).toString() }.getOrElse { trimmed }
    }

    /** Joins a base URL and relative path without doubling reverse-proxy path prefixes. */
    fun absUrl(base: String, path: String): String {
        val cleanBase = base.trim().trimEnd('/')
        val cleanPath = if (path.startsWith("/")) path else "/$path"
        return cleanBase + cleanPath
    }

    fun formatFrom(type: String?, href: String?): String? {
        val t = (type ?: "").lowercase()
        val h = (href ?: "").lowercase().substringBefore('?')
        return when {
            t.contains("epub") || h.endsWith(".epub") -> "epub"
            t.contains("pdf") || h.endsWith(".pdf") -> "pdf"
            t.contains("cbz") || t.contains("comicbook+zip") || h.endsWith(".cbz") -> "cbz"
            t.contains("cbr") || t.contains("comicbook-rar") || h.endsWith(".cbr") -> "cbr"
            t.startsWith("audio/") || h.endsWith(".m4b") || h.endsWith(".mp3") || h.endsWith(".m4a") -> "audio"
            else -> null
        }
    }

    fun bestAcquisition(acquisitions: List<Acquisition>): Acquisition? {
        val rank = mapOf("epub" to 1, "cbz" to 2, "pdf" to 3, "audio" to 4, "cbr" to 5)
        return acquisitions
            .mapNotNull { acq ->
                val fmt = acq.format ?: formatFrom(acq.type, acq.href)
                if (fmt != null) acq.copy(format = fmt) else null
            }
            .minByOrNull { rank[it.format] ?: 99 }
            ?: acquisitions.firstOrNull()
    }

    fun bookId(sourceId: Int, acqHref: String): String =
        sha256Hex("$sourceId:$acqHref").take(16)

    fun authorizedRequest(ref: LibraryRef, url: String, builder: Request.Builder.() -> Unit = {}): Request {
        val req = Request.Builder().url(url)
        if (ref.type == "audiobookshelf") {
            val tok = ref.password.ifBlank { ref.username }
            if (tok.isNotBlank()) req.header("Authorization", "Bearer $tok")
        } else if (ref.username.isNotBlank() || ref.password.isNotBlank()) {
            req.header("Authorization", Credentials.basic(ref.username, ref.password))
        }
        req.header("User-Agent", "Folio-Android/${com.strasserco.folio.BuildConfig.VERSION_NAME}")
        req.builder()
        return req.build()
    }

    suspend fun fetchBytes(ref: LibraryRef, url: String): Pair<ByteArray, String> = withContext(Dispatchers.IO) {
        if (!isValidHttpUrl(url)) throw LocalApiException(400, "Invalid URL")
        http.newCall(authorizedRequest(ref, url)).execute().use { res ->
            if (!res.isSuccessful) throw LocalApiException(res.code, "Library returned HTTP ${res.code}")
            val bytes = res.body?.bytes() ?: ByteArray(0)
            val ct = res.header("Content-Type") ?: ""
            bytes to ct
        }
    }

    suspend fun fetchFeed(ref: LibraryRef, url: String): ParsedFeed {
        if (ref.type == "audiobookshelf") return fetchAbsFeed(ref, url)
        val (bytes, contentType) = fetchBytes(ref, url)
        val text = bytes.toString(Charsets.UTF_8)
        val trimmed = text.trimStart()
        return if (contentType.contains("json", ignoreCase = true) || trimmed.startsWith("{")) {
            parseOpds2(text, url)
        } else {
            parseAtom(text, url)
        }
    }

    fun parseAtom(xml: String, baseUrl: String): ParsedFeed {
        val factory = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
            runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
            runCatching { setFeature("http://xml.org/sax/features/external-general-entities", false) }
            runCatching { setFeature("http://xml.org/sax/features/external-parameter-entities", false) }
        }
        val doc = factory.newDocumentBuilder().parse(ByteArrayInputStream(xml.toByteArray(Charsets.UTF_8)))
        val root = doc.documentElement
        val feedTitle = childText(root, "title") ?: ""

        var nextLink: String? = null
        var prevLink: String? = null
        var startLink: String? = null
        var searchLink: String? = null

        for (el in childElements(root, "link")) {
            val rel = el.getAttribute("rel").lowercase()
            val href = el.getAttribute("href").takeIf { it.isNotBlank() }?.let { resolveUrl(baseUrl, it) } ?: continue
            val type = el.getAttribute("type").lowercase()
            when {
                rel == "next" -> nextLink = href
                rel == "previous" || rel == "prev" -> prevLink = href
                rel == "start" -> startLink = href
                rel == "search" && (type.contains("opensearch") || type.contains("atom") || searchLink == null) -> searchLink = href
            }
        }

        val entries = childElements(root, "entry").mapNotNull { entryEl ->
            val id = childText(entryEl, "id") ?: childText(entryEl, "title") ?: return@mapNotNull null
            val title = childText(entryEl, "title")?.trim().orEmpty().ifBlank { "Untitled" }
            val authors = childElements(entryEl, "author").mapNotNull { childText(it, "name")?.trim()?.takeIf { n -> n.isNotEmpty() } }
            val rawSummary = childText(entryEl, "summary") ?: childText(entryEl, "content") ?: ""
            val summary = stripHtml(rawSummary).takeIf { it.isNotBlank() }
            val updated = childText(entryEl, "updated") ?: childText(entryEl, "published")
            val categories = childElements(entryEl, "category")
                .mapNotNull { it.getAttribute("label").ifBlank { it.getAttribute("term") }.takeIf { c -> c.isNotBlank() } }

            var cover: String? = null
            var thumb: String? = null
            var navHref: String? = null
            val acquisitions = mutableListOf<Acquisition>()

            for (link in childElements(entryEl, "link")) {
                val rel = link.getAttribute("rel").lowercase()
                val rawHref = link.getAttribute("href").takeIf { it.isNotBlank() } ?: continue
                val href = resolveUrl(baseUrl, rawHref)
                val type = link.getAttribute("type").ifBlank { null }
                when {
                    rel.contains("acquisition") -> {
                        acquisitions.add(Acquisition(href = href, type = type, format = formatFrom(type, href)))
                    }
                    rel.contains("image/thumbnail") || rel == "http://opds-spec.org/image/thumbnail" -> {
                        thumb = href
                    }
                    rel.contains("/image") || rel == "http://opds-spec.org/image" || rel == "cover" -> {
                        cover = href
                    }
                    (type?.contains("opds-catalog") == true || rel == "subsection" || rel == "alternate" || rel.isEmpty()) && navHref == null -> {
                        navHref = href
                    }
                }
            }

            val best = bestAcquisition(acquisitions)
            val isBook = acquisitions.isNotEmpty()
            Entry(
                id = id,
                kind = if (isBook) "book" else "nav",
                title = title,
                authors = authors.takeIf { it.isNotEmpty() },
                summary = summary,
                updated = updated,
                cover = cover ?: thumb,
                thumb = thumb ?: cover,
                href = if (!isBook) navHref else null,
                acquisitions = acquisitions.takeIf { it.isNotEmpty() },
                format = best?.format,
                categories = categories.takeIf { it.isNotEmpty() },
            )
        }

        return ParsedFeed(
            title = feedTitle,
            entries = entries,
            links = FeedLinks(next = nextLink, prev = prevLink, start = startLink, search = searchLink),
            url = baseUrl,
        )
    }

    fun parseOpds2(jsonText: String, baseUrl: String): ParsedFeed {
        val obj = FolioJson.parseToJsonElement(jsonText).jsonObject
        val meta = obj["metadata"]?.jsonObject
        val feedTitle = meta?.get("title")?.jsonPrimitive?.contentOrNull ?: ""

        var nextLink: String? = null
        var prevLink: String? = null
        var startLink: String? = null
        var searchLink: String? = null
        obj["links"]?.jsonArray?.forEach { el ->
            val l = el.jsonObject
            val rel = l["rel"]?.let { relString(it) } ?: ""
            val href = l["href"]?.jsonPrimitive?.contentOrNull?.let { resolveUrl(baseUrl, it) } ?: return@forEach
            when (rel) {
                "next" -> nextLink = href
                "previous", "prev" -> prevLink = href
                "start" -> startLink = href
                "search" -> searchLink = href
            }
        }

        val entries = mutableListOf<Entry>()
        obj["navigation"]?.jsonArray?.forEach { el ->
            val n = el.jsonObject
            val href = n["href"]?.jsonPrimitive?.contentOrNull?.let { resolveUrl(baseUrl, it) } ?: return@forEach
            val title = n["title"]?.jsonPrimitive?.contentOrNull ?: "Section"
            entries.add(Entry(id = href, kind = "nav", title = title, href = href))
        }

        fun parsePublication(p: JsonObject): Entry? {
            val pm = p["metadata"]?.jsonObject ?: return null
            val title = pm["title"]?.jsonPrimitive?.contentOrNull ?: return null
            val id = pm["identifier"]?.jsonPrimitive?.contentOrNull ?: title
            val authors = parseOpds2Authors(pm["author"])
            val summary = pm["description"]?.jsonPrimitive?.contentOrNull?.let { stripHtml(it) }?.takeIf { it.isNotBlank() }
            val updated = pm["modified"]?.jsonPrimitive?.contentOrNull ?: pm["published"]?.jsonPrimitive?.contentOrNull
            val images = p["images"]?.jsonArray?.mapNotNull { it.jsonObject["href"]?.jsonPrimitive?.contentOrNull?.let { h -> resolveUrl(baseUrl, h) } }.orEmpty()
            val acqs = p["links"]?.jsonArray?.mapNotNull { linkEl ->
                val l = linkEl.jsonObject
                val rel = l["rel"]?.let { relString(it) } ?: ""
                if (!rel.contains("acquisition") && rel != "http://opds-spec.org/acquisition") return@mapNotNull null
                val href = l["href"]?.jsonPrimitive?.contentOrNull?.let { resolveUrl(baseUrl, it) } ?: return@mapNotNull null
                val type = l["type"]?.jsonPrimitive?.contentOrNull
                Acquisition(href = href, type = type, format = formatFrom(type, href))
            }.orEmpty()
            val best = bestAcquisition(acqs)
            return Entry(
                id = id,
                kind = "book",
                title = title,
                authors = authors.takeIf { it.isNotEmpty() },
                summary = summary,
                updated = updated,
                cover = images.firstOrNull(),
                thumb = images.lastOrNull() ?: images.firstOrNull(),
                acquisitions = acqs.takeIf { it.isNotEmpty() },
                format = best?.format,
            )
        }

        obj["publications"]?.jsonArray?.forEach { el ->
            parsePublication(el.jsonObject)?.let { entries.add(it) }
        }

        val groups = obj["groups"]?.jsonArray?.mapNotNull { gEl ->
            val g = gEl.jsonObject
            val gTitle = g["metadata"]?.jsonObject?.get("title")?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
            val gHref = g["links"]?.jsonArray?.firstOrNull()?.jsonObject?.get("href")?.jsonPrimitive?.contentOrNull?.let { resolveUrl(baseUrl, it) }
            val gEntries = mutableListOf<Entry>()
            g["navigation"]?.jsonArray?.forEach { nEl ->
                val n = nEl.jsonObject
                val href = n["href"]?.jsonPrimitive?.contentOrNull?.let { resolveUrl(baseUrl, it) } ?: return@forEach
                gEntries.add(Entry(id = href, kind = "nav", title = n["title"]?.jsonPrimitive?.contentOrNull ?: "Section", href = href))
            }
            g["publications"]?.jsonArray?.forEach { pEl ->
                parsePublication(pEl.jsonObject)?.let { gEntries.add(it) }
            }
            FeedGroup(title = gTitle, href = gHref, entries = gEntries)
        }.orEmpty()

        return ParsedFeed(
            title = feedTitle,
            entries = entries,
            groups = groups,
            links = FeedLinks(next = nextLink, prev = prevLink, start = startLink, search = searchLink),
            url = baseUrl,
        )
    }

    private fun parseOpds2Authors(el: JsonElement?): List<String> = when (el) {
        is JsonPrimitive -> listOfNotNull(el.contentOrNull)
        is JsonObject -> listOfNotNull(el["name"]?.jsonPrimitive?.contentOrNull)
        is JsonArray -> el.mapNotNull { item ->
            when (item) {
                is JsonPrimitive -> item.contentOrNull
                is JsonObject -> item["name"]?.jsonPrimitive?.contentOrNull
                else -> null
            }
        }
        else -> emptyList()
    }

    private fun relString(el: JsonElement): String = when (el) {
        is JsonPrimitive -> el.contentOrNull ?: ""
        is JsonArray -> el.firstOrNull()?.jsonPrimitive?.contentOrNull ?: ""
        else -> ""
    }

    // MARK: - Audiobookshelf

    suspend fun fetchAbsFeed(ref: LibraryRef, url: String): ParsedFeed {
        val base = ref.url.trim().trimEnd('/')
        val cleanUrl = url.trim().trimEnd('/')
        if (cleanUrl == base || cleanUrl == "$base/api/libraries") {
            val (bytes, _) = fetchBytes(ref, absUrl(base, "/api/libraries"))
            val obj = FolioJson.parseToJsonElement(bytes.toString(Charsets.UTF_8)).jsonObject
            val libs = obj["libraries"]?.jsonArray.orEmpty()
            val entries = libs.mapNotNull { el ->
                val lib = el.jsonObject
                val id = lib["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
                val name = lib["name"]?.jsonPrimitive?.contentOrNull ?: "Library"
                Entry(
                    id = id,
                    kind = "nav",
                    title = name,
                    href = absUrl(base, "/api/libraries/$id/items?sort=addedAt&desc=1&limit=50"),
                )
            }
            return ParsedFeed(title = "Audiobookshelf", entries = entries, url = base)
        }

        val (bytes, _) = fetchBytes(ref, url)
        val obj = FolioJson.parseToJsonElement(bytes.toString(Charsets.UTF_8)).jsonObject
        val results = obj["results"]?.jsonArray ?: obj["libraryItems"]?.jsonArray ?: JsonArray(emptyList())
        val entries = results.mapNotNull { el -> parseAbsItem(base, el.jsonObject) }
        return ParsedFeed(title = "Library", entries = entries, url = url)
    }

    fun parseAbsItem(base: String, item: JsonObject): Entry? {
        val id = item["id"]?.jsonPrimitive?.contentOrNull ?: return null
        val media = item["media"]?.jsonObject ?: return null
        val meta = media["metadata"]?.jsonObject ?: JsonObject(emptyMap())
        val title = meta["title"]?.jsonPrimitive?.contentOrNull ?: "Untitled"
        val author = meta["authorName"]?.jsonPrimitive?.contentOrNull
            ?: meta["authors"]?.jsonArray?.mapNotNull { it.jsonObject["name"]?.jsonPrimitive?.contentOrNull }?.joinToString(", ")
        val summary = meta["description"]?.jsonPrimitive?.contentOrNull?.let { stripHtml(it) }?.takeIf { it.isNotBlank() }
        val series = meta["seriesName"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }
        val addedAt = item["addedAt"]?.jsonPrimitive?.doubleOrNull
        val updated = addedAt?.let { java.time.Instant.ofEpochMilli(it.toLong()).toString() }

        val numAudio = media["numAudioFiles"]?.jsonPrimitive?.intOrNull ?: 0
        val hasEbook = media["ebookFile"] != null && media["ebookFile"] !is kotlinx.serialization.json.JsonNull
        val acqs = mutableListOf<Acquisition>()
        if (numAudio > 0) {
            acqs.add(Acquisition(href = absUrl(base, "/api/items/$id"), type = "audio/mpeg", format = "audio"))
        }
        if (hasEbook) {
            val ext = media["ebookFile"]?.jsonObject?.get("ebookFormat")?.jsonPrimitive?.contentOrNull?.lowercase() ?: "epub"
            acqs.add(Acquisition(href = absUrl(base, "/api/items/$id/ebook"), type = "application/$ext", format = ext))
        }
        val best = bestAcquisition(acqs) ?: Acquisition(href = absUrl(base, "/api/items/$id"), type = "audio/mpeg", format = "audio")
        val cover = absUrl(base, "/api/items/$id/cover")
        return Entry(
            id = id,
            kind = "book",
            title = title,
            authors = author?.takeIf { it.isNotBlank() }?.let { listOf(it) },
            summary = summary,
            updated = updated,
            cover = cover,
            thumb = "$cover?width=400",
            acquisitions = acqs.ifEmpty { listOf(best) },
            format = best.format,
            series = series,
            absId = id,
        )
    }

    suspend fun fetchAbsTracks(ref: LibraryRef, absId: String): List<Track> {
        val base = ref.url.trim().trimEnd('/')
        val (bytes, _) = fetchBytes(ref, absUrl(base, "/api/items/$absId"))
        val obj = FolioJson.parseToJsonElement(bytes.toString(Charsets.UTF_8)).jsonObject
        val files = obj["media"]?.jsonObject?.get("audioFiles")?.jsonArray.orEmpty()
        var offset = 0.0
        return files.mapIndexed { idx, el ->
            val f = el.jsonObject
            val ino = f["ino"]?.jsonPrimitive?.contentOrNull ?: idx.toString()
            val dur = f["duration"]?.jsonPrimitive?.doubleOrNull ?: 0.0
            val start = offset
            offset += dur
            Track(
                index = idx,
                duration = dur,
                startOffset = start,
                url = absUrl(base, "/api/items/$absId/file/$ino"),
            )
        }
    }

    suspend fun syncAbsProgress(
        ref: LibraryRef,
        absId: String,
        percent: Double,
        locator: String,
        currentTime: Double?,
        isFinished: Boolean,
    ) = withContext(Dispatchers.IO) {
        val base = ref.url.trim().trimEnd('/')
        val url = absUrl(base, "/api/me/progress/$absId")
        val payload = buildString {
            append("{")
            append("\"progress\":${percent.coerceIn(0.0, 1.0)},")
            append("\"isFinished\":$isFinished")
            if (currentTime != null) {
                append(",\"currentTime\":$currentTime")
            } else {
                append(",\"ebookProgress\":${percent.coerceIn(0.0, 1.0)}")
                if (locator.isNotBlank()) {
                    append(",\"ebookLocation\":${FolioJson.encodeToString(kotlinx.serialization.serializer<String>(), locator)}")
                }
            }
            append("}")
        }
        runCatching {
            val req = authorizedRequest(ref, url) {
                patch(payload.toRequestBody("application/json".toMediaType()))
            }
            http.newCall(req).execute().close()
        }
    }

    fun recentUrl(ref: LibraryRef, root: ParsedFeed): String {
        if (ref.recentUrl.isNotBlank()) return ref.recentUrl
        if (ref.type == "audiobookshelf") {
            return root.entries.firstOrNull()?.href ?: ref.url
        }
        val candidates = root.entries + root.groups.flatMap { it.entries }
        val match = candidates.firstOrNull { e ->
            !e.isBook && !e.href.isNullOrBlank() &&
                Regex("new|recent|latest|added", RegexOption.IGNORE_CASE).containsMatchIn(e.title)
        }
        return match?.href ?: ref.url
    }

    suspend fun searchTemplate(ref: LibraryRef, root: ParsedFeed): String {
        val link = root.links.search ?: return ""
        if (link.contains("{searchTerms}")) return link
        return runCatching {
            val (bytes, _) = fetchBytes(ref, link)
            val text = bytes.toString(Charsets.UTF_8)
            Regex("""template="([^"]+)"""").find(text)?.groupValues?.get(1)
                ?.replace("&amp;", "&")
                ?.let { resolveUrl(link, it) }
                ?: ""
        }.getOrDefault("")
    }

    suspend fun searchSource(ref: LibraryRef, query: String, template: String): List<Entry> {
        val encoded = URLEncoder.encode(query, "UTF-8")
        if (ref.type == "audiobookshelf") {
            val base = ref.url.trim().trimEnd('/')
            val root = fetchAbsFeed(ref, base)
            val all = mutableListOf<Entry>()
            for (lib in root.entries.take(5)) {
                val (bytes, _) = fetchBytes(ref, absUrl(base, "/api/libraries/${lib.id}/search?q=$encoded&limit=20"))
                val obj = FolioJson.parseToJsonElement(bytes.toString(Charsets.UTF_8)).jsonObject
                obj["book"]?.jsonArray?.forEach { bEl ->
                    val item = bEl.jsonObject["libraryItem"]?.jsonObject ?: return@forEach
                    parseAbsItem(base, item)?.let { all.add(it) }
                }
            }
            return all
        }
        if (template.isBlank()) return emptyList()
        val url = template.replace("{searchTerms}", encoded)
        return fetchFeed(ref, url).entries
    }

    private fun childElements(parent: Element, localName: String): List<Element> {
        val out = mutableListOf<Element>()
        val list = parent.childNodes
        for (i in 0 until list.length) {
            val n = list.item(i)
            if (n.nodeType == Node.ELEMENT_NODE) {
                val el = n as Element
                val name = el.localName ?: el.tagName.substringAfter(':')
                if (name == localName) out.add(el)
            }
        }
        return out
    }

    private fun childText(parent: Element, localName: String): String? =
        childElements(parent, localName).firstOrNull()?.textContent?.trim()?.takeIf { it.isNotEmpty() }
}
