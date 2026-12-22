package com.strasserco.folio.data

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.net.URI
import java.security.MessageDigest
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

val FolioJson: Json = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
    isLenient = true
    coerceInputValues = true
    explicitNulls = false
}

@Serializable
data class AuthInfo(val required: Boolean = false, val ok: Boolean = true)

@Serializable
data class TokenResponse(val token: String = "")

@Serializable
data class OkResponse(val ok: Boolean = true)

@Serializable
data class ErrorBody(val error: String = "")

@Serializable
data class Shortcut(val title: String, val href: String)

@Serializable
data class Source(
    val id: Int,
    val name: String,
    val type: String,
    val url: String,
    val username: String? = null,
    val hasPassword: Boolean? = null,
    val recentUrl: String? = null,
    val color: String? = null,
    val shortcuts: List<Shortcut>? = null,
    val error: String? = null,
) {
    val typeLabel: String
        get() = when (type) {
            "calibre-web" -> "Calibre-Web"
            "calibre" -> "Calibre"
            "komga" -> "Komga"
            "kavita" -> "Kavita"
            "audiobookshelf" -> "Audiobookshelf"
            else -> "OPDS catalog"
        }
}

@Serializable
data class Acquisition(
    val href: String,
    val type: String? = null,
    val format: String? = null,
)

@Serializable
data class Entry(
    val id: String,
    val kind: String,
    val title: String,
    val authors: List<String>? = null,
    val summary: String? = null,
    val updated: String? = null,
    val cover: String? = null,
    val thumb: String? = null,
    val href: String? = null,
    val acquisitions: List<Acquisition>? = null,
    val format: String? = null,
    val categories: List<String>? = null,
    val series: String? = null,
    val seriesIndex: String? = null,
    val sourceId: Int? = null,
    val bookId: String? = null,
    val coverUrl: String? = null,
    val thumbUrl: String? = null,
    val percent: Double? = null,
    val finished: Boolean? = null,
    val opened: Boolean? = null,
    val sourceName: String? = null,
    val absId: String? = null,
) {
    val isBook: Boolean get() = kind == "book"
    val authorLine: String get() = authors.orEmpty().joinToString(", ")
    val imagePath: String? get() = listOfNotNull(thumbUrl, coverUrl).firstOrNull { it.isNotBlank() }
    val readable: Boolean get() = format in setOf("epub", "pdf", "audio", "cbz", "cbr")
    val isNew: Boolean
        get() {
            if (opened == true) return false
            val ms = parseDateMs(updated)
            return ms > 0L && (System.currentTimeMillis() - ms) < 14L * 86_400_000L
        }
}

@Serializable
data class FeedLinks(
    val next: String? = null,
    val prev: String? = null,
    val start: String? = null,
    val search: String? = null,
) {
    val nextUrl: String? get() = next?.takeIf { it.isNotBlank() }
}

@Serializable
data class FeedGroup(
    val title: String,
    val href: String? = null,
    val entries: List<Entry> = emptyList(),
)

@Serializable
data class Feed(
    val title: String? = null,
    val entries: List<Entry> = emptyList(),
    val groups: List<FeedGroup>? = null,
    val links: FeedLinks = FeedLinks(),
    val url: String? = null,
)

@Serializable
data class RecentError(val source: String? = null, val error: String)

@Serializable
data class RecentResponse(
    val items: List<Entry> = emptyList(),
    val errors: List<RecentError>? = null,
)

@Serializable
data class SearchResult(
    val source: Source,
    val entries: List<Entry> = emptyList(),
    val error: String? = null,
)

@Serializable
data class SearchResponse(val results: List<SearchResult> = emptyList())

@Serializable
data class Progress(
    val locator: String = "",
    val percent: Double = 0.0,
    val chapterIndex: Int = 0,
    val chapterTitle: String = "",
    val chapterFraction: Double = 0.0,
    val updatedAt: Double = 0.0,
)

@Serializable
data class Book(
    val id: String,
    val sourceId: Int? = null,
    val title: String,
    val authors: String = "",
    val series: String? = null,
    val summary: String? = null,
    val format: String = "epub",
    val coverUrl: String = "",
    val downloaded: Boolean? = null,
    val progress: Progress = Progress(),
    val recapOffer: Boolean = false,
    val recapMode: String = "offer",
    val finishedAt: Double? = null,
    val lastOpened: Double? = null,
    val archived: Boolean? = null,
    val source: String? = null,
) {
    val isComic: Boolean get() = format == "cbz" || format == "cbr"
    val fromAudiobookshelf: Boolean get() = source == "audiobookshelf"
}

@Serializable
data class DayMinutes(val day: String, val minutes: Int)

@Serializable
data class FinishedBook(
    val id: String,
    val title: String,
    val authors: String = "",
    @SerialName("finished_at") val finishedAt: Double = 0.0,
)

@Serializable
data class MonthBook(
    val id: String,
    val title: String,
    val authors: String = "",
    val minutes: Int = 0,
)

@Serializable
data class Achievement(
    val id: String,
    val title: String,
    val desc: String,
    val earned: Boolean,
)

@Serializable
data class StatsToday(val day: String, val minutes: Int, val goal: Int)

@Serializable
data class StatsStreak(val current: Int, val longest: Int)

@Serializable
data class StatsYear(
    val minutes: Int,
    val finished: List<FinishedBook> = emptyList(),
    val goal: Int,
)

@Serializable
data class StatsMonth(
    val minutes: Int,
    val books: List<MonthBook> = emptyList(),
    val activeDays: Int,
)

@Serializable
data class Stats(
    val today: StatsToday,
    val streak: StatsStreak,
    val week: List<DayMinutes> = emptyList(),
    val days: List<DayMinutes> = emptyList(),
    val year: StatsYear,
    val month: StatsMonth,
    val totalMinutes: Int,
    val percentPerHour: Double? = null,
    val achievements: List<Achievement> = emptyList(),
)

@Serializable
data class RecapJob(
    val status: String,
    val done: Int? = null,
    val total: Int? = null,
    val stage: String? = null,
    val result: String? = null,
    val error: String? = null,
)

@Serializable
data class JobRef(val jobId: String)

@Serializable
data class Annotation(
    val id: String,
    val kind: String,
    val locator: String,
    val text: String = "",
    val note: String? = null,
    val color: String? = null,
    @SerialName("chapter_title") val chapterTitle: String? = null,
    @SerialName("created_at") val createdAt: Double = 0.0,
)

@Serializable
data class AISettings(
    val provider: String = "",
    val geminiKey: String = "",
    val geminiModel: String = "gemini-3.5-flash-lite",
    val ollamaUrl: String = "",
    val ollamaModel: String = "llama3.1:8b",
    val openaiBase: String = "https://api.openai.com/v1",
    val openaiKey: String = "",
    val openaiModel: String = "gpt-4o-mini",
)

@Serializable
data class ServerSettings(
    val dailyGoalMinutes: Int = 30,
    val yearlyGoalBooks: Int = 12,
    val recapMode: String = "offer",
    val recapMinBreakHours: Double = 12.0,
    val aiReady: Boolean? = null,
    val recapMinPercent: Double? = null,
    val ai: AISettings? = null,
)

@Serializable
data class Track(
    val index: Int,
    val duration: Double,
    val startOffset: Double,
    val url: String,
)

@Serializable
data class TracksResponse(val tracks: List<Track> = emptyList())

@Serializable
data class ComicPage(val index: Int, val name: String, val url: String)

@Serializable
data class PagesResponse(val count: Int, val pages: List<ComicPage> = emptyList())

@Serializable
data class BookCharacter(
    val name: String,
    val aka: String = "",
    val role: String = "",
    val description: String = "",
    val fromEarlierBook: Boolean = false,
)

@Serializable
data class DefinitionMeaning(
    val partOfSpeech: String = "",
    val definitions: List<String> = emptyList(),
)

@Serializable
data class Definition(
    val word: String,
    val source: String = "",
    val phonetic: String = "",
    val meanings: List<DefinitionMeaning> = emptyList(),
)

@Serializable
data class ExportSource(
    val id: Int,
    val name: String,
    val type: String,
    val url: String,
    val username: String? = null,
    val password: String? = null,
    val recentUrl: String? = null,
    val color: String? = null,
    val sort: Int? = null,
)

@Serializable
data class ExportBook(
    val id: String,
    val sourceId: Int? = null,
    val title: String,
    val authors: String? = null,
    val series: String? = null,
    val seriesIndex: String? = null,
    val summary: String? = null,
    val cover: String? = null,
    val acqHref: String,
    val acqType: String? = null,
    val format: String? = null,
    val absId: String? = null,
    val addedAt: Double? = null,
    val lastOpened: Double? = null,
    val finishedAt: Double? = null,
    val archivedAt: Double? = null,
    val locator: String? = null,
    val percent: Double? = null,
    val chapterIndex: Int? = null,
    val chapterTitle: String? = null,
    val chapterFraction: Double? = null,
    val progressAt: Double? = null,
)

@Serializable
data class ExportSession(
    val id: String,
    val bookId: String,
    val day: String,
    val startedAt: Double? = null,
    val seconds: Int? = null,
    val pages: Int? = null,
    val percentStart: Double? = null,
    val percentEnd: Double? = null,
    val mode: String? = null,
)

@Serializable
data class ExportAnnotation(
    val id: String,
    val bookId: String,
    val kind: String,
    val locator: String,
    val text: String? = null,
    val note: String? = null,
    val color: String? = null,
    val chapterTitle: String? = null,
    val createdAt: Double? = null,
)

@Serializable
data class ServerExport(
    val sources: List<ExportSource> = emptyList(),
    val books: List<ExportBook> = emptyList(),
    val sessions: List<ExportSession> = emptyList(),
    val annotations: List<ExportAnnotation> = emptyList(),
    val settings: ServerSettings? = null,
)

// Shared utility functions matching iOS LocalUtil.swift

fun parseDateMs(raw: String?): Long {
    if (raw.isNullOrBlank()) return 0L
    val s = raw.trim()
    return runCatching { Instant.parse(s).toEpochMilli() }.getOrNull()
        ?: runCatching { OffsetDateTime.parse(s).toInstant().toEpochMilli() }.getOrNull()
        ?: runCatching {
            LocalDate.parse(s.take(10), DateTimeFormatter.ISO_LOCAL_DATE)
                .atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        }.getOrNull()
        ?: 0L
}

fun todayKey(): String = LocalDate.now().format(DateTimeFormatter.ISO_LOCAL_DATE)

fun formatMinutes(minutes: Int): String =
    if (minutes >= 60) {
        val h = minutes / 60
        val m = minutes % 60
        if (m == 0) "${h}h" else "${h}h ${m}m"
    } else {
        "${minutes}m"
    }

fun normalizeLibraryUrl(raw: String): String {
    val trimmed = raw.trim()
    return runCatching {
        val uri = URI(trimmed)
        val scheme = (uri.scheme ?: "https").lowercase()
        val host = (uri.host ?: "").lowercase()
        val port = uri.port
        val defaultPort = (scheme == "http" && port == 80) || (scheme == "https" && port == 443) || port < 0
        val portPart = if (defaultPort) "" else ":$port"
        val path = (uri.rawPath ?: "").trimEnd('/')
        val query = uri.rawQuery?.let { "?$it" } ?: ""
        "$scheme://$host$portPart$path$query"
    }.getOrElse { trimmed.trimEnd('/').lowercase() }
}

fun isValidHttpUrl(raw: String): Boolean {
    val trimmed = raw.trim()
    if (trimmed.isEmpty()) return false
    return runCatching {
        val u = URI(trimmed)
        val scheme = u.scheme?.lowercase()
        (scheme == "http" || scheme == "https") && !u.host.isNullOrBlank()
    }.getOrDefault(false)
}

fun sha256Hex(input: String): String {
    val bytes = MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
    return bytes.joinToString("") { "%02x".format(it) }
}

fun stripHtml(raw: String): String {
    if (raw.isBlank()) return ""
    var s = raw
        .replace(Regex("<br\\s*/?>", RegexOption.IGNORE_CASE), "\n")
        .replace(Regex("</p>", RegexOption.IGNORE_CASE), "\n\n")
        .replace(Regex("<[^>]+>"), "")
    val entities = mapOf(
        "&nbsp;" to " ",
        "&amp;" to "&",
        "&lt;" to "<",
        "&gt;" to ">",
        "&quot;" to "\"",
        "&#39;" to "'",
        "&apos;" to "'",
        "&mdash;" to "—",
        "&ndash;" to "–",
        "&hellip;" to "…",
        "&rsquo;" to "’",
        "&lsquo;" to "‘",
        "&rdquo;" to "”",
        "&ldquo;" to "“",
    )
    for ((k, v) in entities) s = s.replace(k, v)
    s = Regex("&#x([0-9a-fA-F]+);").replace(s) { m ->
        m.groupValues[1].toIntOrNull(16)?.let { cp ->
            runCatching { String(Character.toChars(cp)) }.getOrNull()
        } ?: m.value
    }
    s = Regex("&#(\\d+);").replace(s) { m ->
        m.groupValues[1].toIntOrNull()?.let { cp ->
            runCatching { String(Character.toChars(cp)) }.getOrNull()
        } ?: m.value
    }
    return s.replace(Regex("[ \\t]+"), " ")
        .replace(Regex("\\n{3,}"), "\n\n")
        .trim()
}
