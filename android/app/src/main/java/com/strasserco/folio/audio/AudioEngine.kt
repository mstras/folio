package com.strasserco.folio.audio

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.OkResponse
import com.strasserco.folio.data.Track
import com.strasserco.folio.data.TracksResponse
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

data class AudioUiState(
    val book: Book? = null,
    val tracks: List<Track> = emptyList(),
    val isLoading: Boolean = false,
    val isPlaying: Boolean = false,
    val currentTimeSec: Double = 0.0,
    val totalDurationSec: Double = 0.0,
    val currentTrackIndex: Int = 0,
    val speed: Float = 1.0f,
    val sleepRemainingSec: Int? = null,
    val error: String? = null,
) {
    val isReady: Boolean get() = book != null && tracks.isNotEmpty()
    val progress: Float
        get() = if (totalDurationSec > 0) (currentTimeSec / totalDurationSec).toFloat().coerceIn(0f, 1f) else 0f
}

@Serializable
private data class ProgressPayload(
    val locator: String,
    val percent: Double,
    val chapterIndex: Int,
    val chapterTitle: String,
    val chapterFraction: Double,
)

class AudioEngine(private val context: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val _state = MutableStateFlow(AudioUiState())
    val state: StateFlow<AudioUiState> = _state.asStateFlow()

    private var player: ExoPlayer? = null
    private var activeApi: FolioApi? = null
    private var loadId: Int = 0
    private var tickJob: Job? = null
    private var lastSyncedSec: Double = -1.0

    @OptIn(UnstableApi::class)
    fun load(book: Book, api: FolioApi) {
        val cur = _state.value
        if (cur.book?.id == book.id && cur.isReady) {
            return
        }
        val myLoadId = ++loadId
        activeApi = api
        stopPlayerOnly()
        _state.value = AudioUiState(book = book, isLoading = true, speed = cur.speed)

        scope.launch {
            try {
                val res = api.get<TracksResponse>("/api/books/${book.id}/tracks")
                if (myLoadId != loadId) return@launch
                val tracks = res.tracks
                if (tracks.isEmpty()) {
                    _state.value = AudioUiState(error = "No audio tracks found for this book.")
                    return@launch
                }

                val headers = buildMap<String, String> {
                    putAll(api.authHeaders())
                    if (api.isLocal && api.local != null && book.sourceId != null) {
                        val src = api.local.store.source(book.sourceId)
                        if (src != null) {
                            val r = api.local.ref(src)
                            if (r.type == "audiobookshelf") {
                                val tok = r.password.ifBlank { r.username }
                                if (tok.isNotBlank()) put("Authorization", "Bearer $tok")
                            } else if (r.username.isNotBlank() || r.password.isNotBlank()) {
                                put("Authorization", okhttp3.Credentials.basic(r.username, r.password))
                            }
                        }
                    }
                }

                val dataSourceFactory = DefaultHttpDataSource.Factory()
                    .setDefaultRequestProperties(headers)
                    .setAllowCrossProtocolRedirects(true)

                val attrs = AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
                    .build()

                val exo = ExoPlayer.Builder(context)
                    .setMediaSourceFactory(DefaultMediaSourceFactory(dataSourceFactory))
                    .setAudioAttributes(attrs, true)
                    .setHandleAudioBecomingNoisy(true)
                    .build()

                val items = tracks.mapIndexed { idx, t ->
                    val resolved = if (api.isLocal) t.url else api.resolveUrl(t.url)
                    MediaItem.Builder()
                        .setUri(resolved)
                        .setMediaMetadata(
                            MediaMetadata.Builder()
                                .setTitle(book.title)
                                .setArtist(book.authors)
                                .setTrackNumber(idx + 1)
                                .build()
                        )
                        .build()
                }

                exo.setMediaItems(items)
                exo.setPlaybackSpeed(_state.value.speed)

                val totalDur = tracks.sumOf { it.duration }
                val startSec = book.progress.locator.toDoubleOrNull()
                    ?: if (totalDur > 0 && book.progress.percent > 0) totalDur * book.progress.percent else 0.0

                exo.addListener(object : Player.Listener {
                    override fun onIsPlayingChanged(isPlaying: Boolean) {
                        _state.update { it.copy(isPlaying = isPlaying) }
                        if (!isPlaying) syncProgressNow()
                    }

                    override fun onPlayerError(error: PlaybackException) {
                        _state.update { it.copy(isPlaying = false, isLoading = false, error = error.localizedMessage ?: "Audio playback failed") }
                    }
                })

                player = exo
                exo.prepare()
                seekToGlobal(startSec, tracks)
                exo.play()

                _state.update {
                    it.copy(
                        tracks = tracks,
                        totalDurationSec = totalDur,
                        currentTimeSec = startSec,
                        isLoading = false,
                        error = null,
                    )
                }
                startTicker()
            } catch (t: Throwable) {
                if (myLoadId == loadId) {
                    _state.value = AudioUiState(error = t.message ?: "Couldn't load audiobook")
                }
            }
        }
    }

    fun togglePlayPause() {
        val exo = player ?: return
        if (exo.isPlaying) exo.pause() else exo.play()
    }

    fun skipBy(deltaSec: Double) {
        val s = _state.value
        if (!s.isReady) return
        val max = s.totalDurationSec.takeIf { it > 0 } ?: Double.MAX_VALUE
        seekToGlobal((s.currentTimeSec + deltaSec).coerceIn(0.0, max), s.tracks)
    }

    fun seekToFraction(fraction: Float) {
        val s = _state.value
        if (!s.isReady || s.totalDurationSec <= 0) return
        seekToGlobal(s.totalDurationSec * fraction.coerceIn(0f, 1f), s.tracks)
    }

    fun selectTrack(index: Int) {
        val s = _state.value
        val track = s.tracks.getOrNull(index) ?: return
        player?.seekTo(index, 0L)
        _state.update { it.copy(currentTrackIndex = index, currentTimeSec = track.startOffset) }
    }

    fun setSpeed(speed: Float) {
        val clamped = speed.coerceIn(0.5f, 3.0f)
        player?.setPlaybackSpeed(clamped)
        _state.update { it.copy(speed = clamped) }
    }

    fun setSleepTimerMinutes(minutes: Int?) {
        _state.update { it.copy(sleepRemainingSec = minutes?.times(60)) }
    }

    fun reset() {
        loadId++
        syncProgressNow()
        stopPlayerOnly()
        activeApi = null
        _state.value = AudioUiState()
    }

    private fun stopPlayerOnly() {
        tickJob?.cancel()
        tickJob = null
        player?.release()
        player = null
    }

    private fun seekToGlobal(targetSec: Double, tracks: List<Track>) {
        val exo = player ?: return
        if (tracks.size <= 1) {
            exo.seekTo(0, (targetSec * 1000.0).toLong().coerceAtLeast(0L))
            _state.update { it.copy(currentTimeSec = targetSec, currentTrackIndex = 0) }
            return
        }
        val idx = tracks.indexOfLast { targetSec >= it.startOffset }.coerceAtLeast(0)
        val localMs = ((targetSec - tracks[idx].startOffset) * 1000.0).toLong().coerceAtLeast(0L)
        exo.seekTo(idx, localMs)
        _state.update { it.copy(currentTimeSec = targetSec, currentTrackIndex = idx) }
    }

    private fun startTicker() {
        tickJob?.cancel()
        tickJob = scope.launch {
            while (isActive) {
                delay(1000L)
                val exo = player ?: continue
                val s = _state.value
                val idx = exo.currentMediaItemIndex.coerceIn(0, (s.tracks.size - 1).coerceAtLeast(0))
                val posSec = (exo.currentPosition.coerceAtLeast(0L)) / 1000.0
                val trackOffset = s.tracks.getOrNull(idx)?.startOffset ?: 0.0
                val globalSec = trackOffset + posSec
                val totalDur = if (s.totalDurationSec > 0) s.totalDurationSec
                else (exo.duration.takeIf { it > 0 }?.div(1000.0) ?: 0.0)

                var nextSleep = s.sleepRemainingSec
                if (nextSleep != null && exo.isPlaying) {
                    nextSleep -= 1
                    if (nextSleep <= 0) {
                        exo.pause()
                        nextSleep = null
                    }
                }

                _state.update {
                    it.copy(
                        currentTimeSec = globalSec,
                        totalDurationSec = totalDur,
                        currentTrackIndex = idx,
                        isPlaying = exo.isPlaying,
                        sleepRemainingSec = nextSleep,
                    )
                }

                if (exo.isPlaying && kotlin.math.abs(globalSec - lastSyncedSec) >= 15.0) {
                    syncProgressNow()
                }
            }
        }
    }

    fun syncProgressNow() {
        val s = _state.value
        val book = s.book ?: return
        val api = activeApi ?: return
        if (!s.isReady || s.currentTimeSec <= 0.0) return
        lastSyncedSec = s.currentTimeSec
        val pct = if (s.totalDurationSec > 0) (s.currentTimeSec / s.totalDurationSec).coerceIn(0.0, 1.0) else 0.0
        scope.launch {
            runCatching {
                api.put<ProgressPayload, OkResponse>(
                    "/api/books/${book.id}/progress",
                    ProgressPayload(
                        locator = "%.1f".format(s.currentTimeSec),
                        percent = pct,
                        chapterIndex = s.currentTrackIndex,
                        chapterTitle = "Part ${s.currentTrackIndex + 1}",
                        chapterFraction = 0.0,
                    )
                )
            }
        }
    }
}
