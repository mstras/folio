package com.strasserco.folio.data

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import java.io.File

@Serializable
data class LSource(
    val id: Int,
    var name: String,
    var type: String,
    var url: String,
    var username: String = "",
    var recentUrl: String = "",
    var color: String = "#EAA53C",
    var sort: Int = 0,
    var deleted: Boolean = false,
    var updatedAt: Double = System.currentTimeMillis().toDouble(),
)

@Serializable
data class LBook(
    val id: String,
    var sourceId: Int? = null,
    var title: String,
    var authors: String = "",
    var series: String = "",
    var seriesIndex: String = "",
    var summary: String = "",
    var cover: String = "",
    var acqHref: String = "",
    var acqType: String = "",
    var format: String = "epub",
    var absId: String = "",
    var addedAt: Double = System.currentTimeMillis().toDouble(),
    var lastOpened: Double = 0.0,
    var finishedAt: Double = 0.0,
    var archivedAt: Double = 0.0,
    var deleted: Boolean = false,
    var updatedAt: Double = System.currentTimeMillis().toDouble(),
)

@Serializable
data class LProgress(
    var locator: String = "",
    var percent: Double = 0.0,
    var chapterIndex: Int = 0,
    var chapterTitle: String = "",
    var chapterFraction: Double = 0.0,
    var updatedAt: Double = 0.0,
)

@Serializable
data class LSession(
    val id: String,
    val bookId: String,
    val day: String,
    val startedAt: Double,
    val seconds: Int,
    val pages: Int = 0,
    val percentStart: Double = 0.0,
    val percentEnd: Double = 0.0,
    val mode: String = "read",
)

@Serializable
data class LAnnotation(
    val id: String,
    val bookId: String,
    var kind: String,
    var locator: String,
    var text: String = "",
    var note: String = "",
    var color: String = "amber",
    var chapterTitle: String = "",
    val createdAt: Double = System.currentTimeMillis().toDouble(),
    var deleted: Boolean = false,
    var updatedAt: Double = System.currentTimeMillis().toDouble(),
)

@Serializable
data class LSettings(
    var dailyGoalMinutes: Int = 30,
    var yearlyGoalBooks: Int = 12,
    var recapMode: String = "offer",
    var recapMinBreakHours: Double = 12.0,
    var recapMinPercent: Double = 0.03,
    var aiProvider: String = "",
    var geminiModel: String = "gemini-3.5-flash-lite",
    var ollamaUrl: String = "",
    var ollamaModel: String = "llama3.1:8b",
    var openaiBase: String = "https://api.openai.com/v1",
    var openaiModel: String = "gpt-4o-mini",
    var updatedAt: Double = 0.0,
)

@Serializable
data class LState(
    var nextSourceId: Int = 1,
    val sources: MutableMap<String, LSource> = mutableMapOf(),
    val books: MutableMap<String, LBook> = mutableMapOf(),
    val progress: MutableMap<String, LProgress> = mutableMapOf(),
    val sessions: MutableMap<String, LSession> = mutableMapOf(),
    val annotations: MutableMap<String, LAnnotation> = mutableMapOf(),
    var settings: LSettings = LSettings(),
)

class LocalStore(private val dir: File) {
    private val file = File(dir, "state.json")
    private val lock = Any()
    private var state: LState

    init {
        dir.mkdirs()
        state = load()
    }

    private fun load(): LState {
        if (!file.exists()) return LState()
        return runCatching {
            FolioJson.decodeFromString<LState>(file.readText(Charsets.UTF_8))
        }.getOrElse { LState() }
    }

    private fun persistLocked() {
        val tmp = File(dir, "state.json.tmp")
        tmp.writeText(FolioJson.encodeToString(state), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
            tmp.delete()
        }
    }

    fun <T> read(block: (LState) -> T): T = synchronized(lock) { block(state) }

    fun <T> mutate(block: (LState) -> T): T = synchronized(lock) {
        val res = block(state)
        persistLocked()
        res
    }

    fun source(id: Int): LSource? = read { s -> s.sources[id.toString()]?.takeIf { !it.deleted } }

    fun activeSources(): List<LSource> = read { s ->
        s.sources.values.filter { !it.deleted }.sortedWith(compareBy({ it.sort }, { it.id }))
    }

    fun book(id: String): LBook? = read { s -> s.books[id]?.takeIf { !it.deleted } }

    fun activeBooks(): List<LBook> = read { s -> s.books.values.filter { !it.deleted } }
}
