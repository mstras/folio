package com.strasserco.folio.ui

import android.app.Application
import android.content.Context
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.strasserco.folio.FolioApplication
import com.strasserco.folio.data.Acquisition
import com.strasserco.folio.data.ApiException
import com.strasserco.folio.data.AuthInfo
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.Entry
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.LocalSummary
import com.strasserco.folio.data.OkResponse
import com.strasserco.folio.data.RecentResponse
import com.strasserco.folio.data.SecretStore
import com.strasserco.folio.data.ServerExport
import com.strasserco.folio.data.ServerSettings
import com.strasserco.folio.data.Source
import com.strasserco.folio.data.Stats
import com.strasserco.folio.data.TokenResponse
import com.strasserco.folio.data.isValidHttpUrl
import com.strasserco.folio.data.normalizeLibraryUrl
import com.strasserco.folio.data.todayKey
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

data class HandoffReport(
    val switched: Boolean,
    val sourcesCopied: Int,
    val booksCopied: Int,
    val sessionsCopied: Int,
    val annotationsCopied: Int,
    val errors: List<String>,
)

data class AppUiState(
    val api: FolioApi? = null,
    val isLocal: Boolean = false,
    val serverHostLabel: String = "",
    val reading: List<Book> = emptyList(),
    val recent: List<Entry> = emptyList(),
    val sources: List<Source> = emptyList(),
    val stats: Stats? = null,
    val isRefreshing: Boolean = false,
    val error: String? = null,
    val activeBook: Book? = null,
    val cacheGeneration: Int = 0,
)

@Serializable
private data class LoginBody(val password: String)

@Serializable
private data class AddBookBody(
    val sourceId: Int? = null,
    val title: String,
    val authors: List<String> = emptyList(),
    val series: String? = null,
    val seriesIndex: String? = null,
    val summary: String? = null,
    val cover: String? = null,
    val acquisitions: List<Acquisition> = emptyList(),
    val format: String? = null,
    val absId: String? = null,
)

@Serializable
private data class CreateSourceBody(
    val name: String,
    val type: String,
    val url: String,
    val username: String = "",
    val password: String = "",
    val recentUrl: String = "",
    val color: String = "#EAA53C",
)

@Serializable
private data class ProgressSyncBody(
    val locator: String,
    val percent: Double,
    val chapterIndex: Int,
    val chapterTitle: String,
    val chapterFraction: Double,
    val updatedAt: Double,
)

@Serializable
private data class FlagBody(val finished: Boolean? = null, val archived: Boolean? = null, val at: Double? = null)

@Serializable
private data class SessionSyncBody(
    val bookId: String,
    val day: String,
    val startedAt: Double,
    val seconds: Int,
    val pages: Int,
    val percentStart: Double,
    val percentEnd: Double,
    val mode: String,
)

@Serializable
private data class AnnotationSyncBody(
    val id: String,
    val kind: String,
    val locator: String,
    val text: String,
    val note: String,
    val color: String,
    val chapterTitle: String,
    val createdAt: Double,
)

class AppViewModel(application: Application) : AndroidViewModel(application) {
    private val app = application as FolioApplication
    private val prefs = app.getSharedPreferences("folio_prefs", Context.MODE_PRIVATE)
    val audioEngine = app.audioEngine

    private val _state = MutableStateFlow(AppUiState())
    val state: StateFlow<AppUiState> = _state.asStateFlow()

    private var lastRefreshMs: Long = 0L

    init {
        restoreSession()
    }

    fun localSummary(): LocalSummary = app.localBackend.localSummary()

    private fun restoreSession() {
        when (prefs.getString("mode", null)) {
            "local" -> activateLocal()
            "server" -> {
                val url = prefs.getString("serverURL", null)?.takeIf { isValidHttpUrl(it) }
                if (url != null) {
                    val token = app.secrets.get(SecretStore.SERVER_TOKEN)
                    activateServer(url, token)
                }
            }
        }
    }

    private fun hostLabel(url: String): String = runCatching {
        val u = java.net.URI(url)
        if (u.port > 0) "${u.host}:${u.port}" else u.host ?: url
    }.getOrDefault(url)

    private fun activateLocal() {
        val api = FolioApi(
            baseUrl = "folio-local://device",
            local = app.localBackend,
            booksDir = app.booksDir,
            cacheDir = app.localCacheDir,
        )
        _state.update {
            it.copy(
                api = api,
                isLocal = true,
                serverHostLabel = "This device",
                error = null,
                cacheGeneration = it.cacheGeneration + 1,
            )
        }
        refresh()
    }

    private fun activateServer(url: String, token: String) {
        val clean = url.trim().trimEnd('/')
        val api = FolioApi(
            baseUrl = clean,
            token = token,
            local = null,
            booksDir = app.booksDir,
            cacheDir = app.localCacheDir,
        )
        _state.update {
            it.copy(
                api = api,
                isLocal = false,
                serverHostLabel = hostLabel(clean),
                error = null,
                cacheGeneration = it.cacheGeneration + 1,
            )
        }
        refresh()
    }

    fun useOnDevice() {
        audioEngine.reset()
        prefs.edit().putString("mode", "local").apply()
        activateLocal()
    }

    suspend fun probeServer(rawUrl: String): Result<AuthInfo> = runCatching {
        val clean = normalizeServerInput(rawUrl)
        if (!isValidHttpUrl(clean)) error("Enter a valid http:// or https:// server address.")
        val temp = FolioApi(clean, "", null, app.booksDir, app.localCacheDir)
        temp.get<AuthInfo>("/api/auth")
    }

    suspend fun connectServer(rawUrl: String, password: String): Result<Unit> = runCatching {
        val clean = normalizeServerInput(rawUrl)
        if (!isValidHttpUrl(clean)) error("Enter a valid http:// or https:// server address.")
        val temp = FolioApi(clean, "", null, app.booksDir, app.localCacheDir)
        val auth = temp.get<AuthInfo>("/api/auth")
        val token = if (auth.required && !auth.ok) {
            if (password.isBlank()) error("This Folio server requires a password.")
            temp.post<LoginBody, TokenResponse>("/api/auth/login", LoginBody(password)).token
        } else {
            ""
        }
        audioEngine.reset()
        prefs.edit().putString("mode", "server").putString("serverURL", clean).apply()
        app.secrets.set(SecretStore.SERVER_TOKEN, token)
        activateServer(clean, token)
    }

    fun signOut() {
        audioEngine.reset()
        prefs.edit().remove("mode").remove("serverURL").apply()
        app.secrets.delete(SecretStore.SERVER_TOKEN)
        _state.value = AppUiState(cacheGeneration = _state.value.cacheGeneration + 1)
    }

    fun clearError() {
        _state.update { it.copy(error = null) }
    }

    fun openBook(book: Book) {
        _state.update { it.copy(activeBook = book) }
    }

    fun closeBook() {
        _state.update { it.copy(activeBook = null) }
        refresh()
    }

    fun openBookById(bookId: String) {
        val api = _state.value.api ?: return
        viewModelScope.launch {
            runCatching { api.get<Book>("/api/books/$bookId") }
                .onSuccess { openBook(it) }
                .onFailure { e -> _state.update { it.copy(error = e.message) } }
        }
    }

    suspend fun prepareEntry(entry: Entry): Result<Book> {
        val api = _state.value.api ?: return Result.failure(IllegalStateException("Not connected"))
        return runCatching {
            api.post<AddBookBody, Book>(
                "/api/books",
                AddBookBody(
                    sourceId = entry.sourceId,
                    title = entry.title,
                    authors = entry.authors.orEmpty(),
                    series = entry.series,
                    seriesIndex = entry.seriesIndex,
                    summary = entry.summary,
                    cover = entry.cover,
                    acquisitions = entry.acquisitions.orEmpty(),
                    format = entry.format,
                    absId = entry.absId,
                ),
            )
        }
    }

    fun refreshIfStale() {
        if (_state.value.activeBook != null) return
        if (System.currentTimeMillis() - lastRefreshMs < 30_000L) return
        refresh()
    }

    fun refresh(forceRemote: Boolean = false) {
        val api = _state.value.api ?: return
        viewModelScope.launch {
            _state.update { it.copy(isRefreshing = true, error = null) }
            try {
                coroutineScope {
                    val readingJob = async { api.get<List<Book>>("/api/books?status=reading") }
                    val recentJob = async { api.get<RecentResponse>("/api/recent?limit=30" + if (forceRemote) "&refresh=1" else "") }
                    val sourcesJob = async { api.get<List<Source>>("/api/sources") }
                    val statsJob = async { runCatching { api.get<Stats>("/api/stats?today=${todayKey()}") }.getOrNull() }

                    val reading = readingJob.await()
                    val recent = recentJob.await()
                    val sources = sourcesJob.await()
                    val stats = statsJob.await()

                    lastRefreshMs = System.currentTimeMillis()
                    _state.update {
                        it.copy(
                            reading = reading,
                            recent = recent.items,
                            sources = sources,
                            stats = stats,
                            isRefreshing = false,
                            error = recent.errors?.firstOrNull()?.let { err -> "${err.source ?: "Library"}: ${err.error}" },
                        )
                    }
                }
            } catch (e: ApiException.Unauthorized) {
                signOut()
                _state.update { it.copy(error = e.message) }
            } catch (e: Throwable) {
                _state.update { it.copy(isRefreshing = false, error = e.message ?: "Couldn't refresh library") }
            }
        }
    }

    // MARK: - Bidirectional Handoff (On-Device <-> Self-Hosted Server)

    suspend fun moveToServer(
        rawUrl: String,
        password: String,
        onProgress: (String) -> Unit,
    ): HandoffReport {
        val clean = normalizeServerInput(rawUrl)
        if (!isValidHttpUrl(clean)) error("Enter a valid http:// or https:// server address.")
        val target = FolioApi(clean, "", null, app.booksDir, app.localCacheDir)
        onProgress("Connecting to server…")
        val auth = target.get<AuthInfo>("/api/auth")
        val token = if (auth.required && !auth.ok) {
            if (password.isBlank()) error("This Folio server requires a password.")
            target.post<LoginBody, TokenResponse>("/api/auth/login", LoginBody(password)).token
        } else ""
        target.token = token

        val errors = mutableListOf<String>()
        val local = app.localBackend
        val localSources = local.store.activeSources()
        val existingServerSources = runCatching { target.get<List<Source>>("/api/sources") }.getOrDefault(emptyList())
        val serverByKey = existingServerSources.associateBy { "${it.type}|${normalizeLibraryUrl(it.url)}" }

        val sourceIdMap = mutableMapOf<Int, Int>()
        var sourcesCopied = 0
        for (src in localSources) {
            onProgress("Syncing library ${src.name}…")
            val key = "${src.type}|${normalizeLibraryUrl(src.url)}"
            val matched = serverByKey[key]
            if (matched != null) {
                sourceIdMap[src.id] = matched.id
            } else {
                runCatching {
                    val created = target.post<CreateSourceBody, Source>(
                        "/api/sources",
                        CreateSourceBody(
                            name = src.name,
                            type = src.type,
                            url = src.url,
                            username = src.username,
                            password = app.secrets.get(SecretStore.sourceKey(src.id)),
                            recentUrl = src.recentUrl,
                            color = src.color,
                        ),
                    )
                    sourceIdMap[src.id] = created.id
                    sourcesCopied++
                }.onFailure { e -> errors.add("${src.name}: ${e.message}") }
            }
        }

        if (localSources.isNotEmpty() && sourceIdMap.isEmpty()) {
            return HandoffReport(
                switched = false,
                sourcesCopied = 0,
                booksCopied = 0,
                sessionsCopied = 0,
                annotationsCopied = 0,
                errors = errors.ifEmpty { listOf("Couldn't migrate any libraries to the server; stayed on-device.") },
            )
        }

        val bookIdMap = mutableMapOf<String, String>()
        var booksCopied = 0
        val localBooks = local.store.activeBooks()
        for (b in localBooks) {
            onProgress("Copying ${b.title}…")
            val mappedSid = b.sourceId?.let { sourceIdMap[it] }
            runCatching {
                val created = target.post<AddBookBody, Book>(
                    "/api/books",
                    AddBookBody(
                        sourceId = mappedSid,
                        title = b.title,
                        authors = b.authors.split(",").map { it.trim() }.filter { it.isNotEmpty() },
                        series = b.series.takeIf { it.isNotBlank() },
                        seriesIndex = b.seriesIndex.takeIf { it.isNotBlank() },
                        summary = b.summary.takeIf { it.isNotBlank() },
                        cover = b.cover.takeIf { it.isNotBlank() },
                        acquisitions = listOf(Acquisition(b.acqHref, b.acqType.takeIf { it.isNotBlank() }, b.format)),
                        format = b.format,
                        absId = b.absId.takeIf { it.isNotBlank() },
                    ),
                )
                bookIdMap[b.id] = created.id
                booksCopied++

                // Hard-link cached file & EPUB locations (zero extra disk space, preserves on-device copy)
                FolioApi.linkOrCopy(local.bookFile(b.id, b.format), target.localFile(created.id, b.format))
                FolioApi.linkOrCopy(target.locationsFile(b.id), target.locationsFile(created.id))

                val localProg = local.store.read { it.progress[b.id] }
                if (localProg != null && localProg.updatedAt > created.progress.updatedAt) {
                    target.put<ProgressSyncBody, OkResponse>(
                        "/api/books/${created.id}/progress",
                        ProgressSyncBody(
                            locator = localProg.locator,
                            percent = localProg.percent,
                            chapterIndex = localProg.chapterIndex,
                            chapterTitle = localProg.chapterTitle,
                            chapterFraction = localProg.chapterFraction,
                            updatedAt = localProg.updatedAt,
                        ),
                    )
                }
                if (b.finishedAt > 0.0 && (created.finishedAt ?: 0.0) == 0.0) {
                    target.post<FlagBody, Book>("/api/books/${created.id}/finished", FlagBody(finished = true, at = b.finishedAt))
                }
                if (b.archivedAt > 0.0 && created.archived != true) {
                    target.post<FlagBody, Book>("/api/books/${created.id}/archive", FlagBody(archived = true, at = b.archivedAt))
                }
            }.onFailure { e -> errors.add("${b.title}: ${e.message}") }
        }

        var sessionsCopied = 0
        onProgress("Copying reading history…")
        for (s in local.store.read { it.sessions.values.toList() }) {
            val mappedBookId = bookIdMap[s.bookId] ?: continue
            runCatching {
                target.post<SessionSyncBody, OkResponse>(
                    "/api/sessions",
                    SessionSyncBody(mappedBookId, s.day, s.startedAt, s.seconds, s.pages, s.percentStart, s.percentEnd, s.mode),
                )
                sessionsCopied++
            }
        }

        var annotationsCopied = 0
        onProgress("Copying highlights & bookmarks…")
        for (a in local.store.read { it.annotations.values.filter { !it.deleted } }) {
            val mappedBookId = bookIdMap[a.bookId] ?: continue
            runCatching {
                target.post<AnnotationSyncBody, OkResponse>(
                    "/api/books/$mappedBookId/annotations",
                    AnnotationSyncBody(a.id, a.kind, a.locator, a.text, a.note, a.color, a.chapterTitle, a.createdAt),
                )
                annotationsCopied++
            }
        }

        val localSettings = local.store.read { it.settings }
        if (localSettings.updatedAt > 0.0) {
            runCatching {
                target.put<ServerSettings, ServerSettings>(
                    "/api/settings",
                    ServerSettings(
                        dailyGoalMinutes = localSettings.dailyGoalMinutes,
                        yearlyGoalBooks = localSettings.yearlyGoalBooks,
                        recapMode = localSettings.recapMode,
                        recapMinBreakHours = localSettings.recapMinBreakHours,
                    ),
                )
            }
        }

        audioEngine.reset()
        prefs.edit().putString("mode", "server").putString("serverURL", clean).apply()
        app.secrets.set(SecretStore.SERVER_TOKEN, token)
        activateServer(clean, token)

        return HandoffReport(true, sourcesCopied, booksCopied, sessionsCopied, annotationsCopied, errors)
    }

    suspend fun moveToDevice(onProgress: (String) -> Unit): HandoffReport {
        val currentApi = _state.value.api ?: error("Not connected to a Folio server")
        if (currentApi.isLocal) error("Already using Folio on this device")

        onProgress("Exporting libraries and reading history from server…")
        val export = currentApi.get<ServerExport>("/api/export")

        onProgress("Importing data onto this device…")
        val imported = app.localBackend.importFromServer(export)

        onProgress("Linking downloaded book files…")
        for ((oldId, newPair) in imported.bookIdMap) {
            val (newId, fmt) = newPair
            FolioApi.linkOrCopy(currentApi.localFile(oldId, fmt), app.localBackend.bookFile(newId, fmt))
            FolioApi.linkOrCopy(currentApi.locationsFile(oldId), currentApi.locationsFile(newId))
        }

        audioEngine.reset()
        prefs.edit().putString("mode", "local").apply()
        activateLocal()

        return HandoffReport(
            switched = true,
            sourcesCopied = imported.sourcesAdded,
            booksCopied = imported.booksImported,
            sessionsCopied = imported.sessionsImported,
            annotationsCopied = imported.annotationsImported,
            errors = emptyList(),
        )
    }

    private fun normalizeServerInput(raw: String): String {
        val trimmed = raw.trim().trimEnd('/')
        return if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) trimmed else "https://$trimmed"
    }
}
