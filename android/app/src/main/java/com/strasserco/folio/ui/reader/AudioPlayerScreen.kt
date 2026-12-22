package com.strasserco.folio.ui.reader

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.FormatListBulleted
import androidx.compose.material.icons.filled.Forward30
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Nightlight
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay30
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.strasserco.folio.audio.AudioEngine
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.ui.components.BookCover

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AudioPlayerScreen(
    api: FolioApi,
    book: Book,
    audioEngine: AudioEngine,
    cacheGeneration: Int,
    onMinimize: () -> Unit,
) {
    val audio by audioEngine.state.collectAsState()
    var showTracks by remember { mutableStateOf(false) }
    var showSleep by remember { mutableStateOf(false) }
    var scrubbing by remember { mutableStateOf(false) }
    var scrubValue by remember { mutableFloatStateOf(0f) }

    LaunchedEffect(book.id) {
        audioEngine.load(book, api)
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Now listening", style = MaterialTheme.typography.titleMedium) },
                navigationIcon = {
                    IconButton(onClick = onMinimize) {
                        Icon(Icons.Default.KeyboardArrowDown, contentDescription = "Minimize player")
                    }
                },
                actions = {
                    if (audio.tracks.size > 1) {
                        IconButton(onClick = { showTracks = true }) {
                            Icon(Icons.AutoMirrored.Filled.FormatListBulleted, contentDescription = "Parts")
                        }
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 24.dp, vertical = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Spacer(Modifier.height(4.dp))

            BookCover(
                api = api,
                path = book.coverUrl,
                title = book.title,
                author = book.authors,
                cacheGeneration = cacheGeneration,
                modifier = Modifier.width(240.dp),
                cornerRadius = 18.dp,
                aspectRatio = 1f,
            )

            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
                Text(book.title, style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (book.authors.isNotBlank()) {
                    Spacer(Modifier.height(4.dp))
                    Text(book.authors, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (audio.tracks.size > 1) {
                    Spacer(Modifier.height(4.dp))
                    Text("Part ${audio.currentTrackIndex + 1} of ${audio.tracks.size}", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
                }
            }

            if (audio.error != null) {
                Text(audio.error!!, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
            }

            Column(modifier = Modifier.fillMaxWidth()) {
                val sliderVal = if (scrubbing) scrubValue else audio.progress
                Slider(
                    value = sliderVal,
                    onValueChange = { scrubbing = true; scrubValue = it },
                    onValueChangeFinished = {
                        scrubbing = false
                        audioEngine.seekToFraction(scrubValue)
                    },
                    enabled = audio.isReady && audio.totalDurationSec > 0,
                )
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(formatClock(if (scrubbing) audio.totalDurationSec * scrubValue else audio.currentTimeSec), style = MaterialTheme.typography.labelSmall)
                    Text(formatClock(audio.totalDurationSec), style = MaterialTheme.typography.labelSmall)
                }
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(24.dp),
            ) {
                IconButton(onClick = { audioEngine.skipBy(-30.0) }, enabled = audio.isReady) {
                    Icon(Icons.Default.Replay30, contentDescription = "Back 30 seconds", modifier = Modifier.size(34.dp))
                }
                FilledIconButton(
                    onClick = { audioEngine.togglePlayPause() },
                    enabled = audio.isReady && !audio.isLoading,
                    modifier = Modifier.size(68.dp),
                ) {
                    if (audio.isLoading) {
                        CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.dp)
                    } else {
                        Icon(
                            if (audio.isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                            contentDescription = if (audio.isPlaying) "Pause" else "Play",
                            modifier = Modifier.size(38.dp),
                        )
                    }
                }
                IconButton(onClick = { audioEngine.skipBy(30.0) }, enabled = audio.isReady) {
                    Icon(Icons.Default.Forward30, contentDescription = "Forward 30 seconds", modifier = Modifier.size(34.dp))
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val speeds = listOf(0.75f, 1.0f, 1.25f, 1.5f, 2.0f)
                val nextSpeed = speeds[(speeds.indexOfFirst { kotlin.math.abs(it - audio.speed) < 0.05f } + 1) % speeds.size]
                TextButton(onClick = { audioEngine.setSpeed(nextSpeed) }) {
                    Text("${audio.speed}×")
                }

                TextButton(onClick = { showSleep = true }) {
                    Icon(Icons.Default.Nightlight, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(
                        audio.sleepRemainingSec?.let { "Sleep ${formatClock(it.toDouble())}" } ?: "Sleep timer"
                    )
                }
            }
        }
    }

    if (showTracks) {
        ModalBottomSheet(onDismissRequest = { showTracks = false }) {
            LazyColumn(Modifier.padding(horizontal = 20.dp).padding(bottom = 28.dp)) {
                item { Text("Parts", style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(bottom = 12.dp)) }
                itemsIndexed(audio.tracks) { idx, track ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                audioEngine.selectTrack(idx)
                                showTracks = false
                            }
                            .padding(vertical = 12.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            "Part ${idx + 1}",
                            color = if (idx == audio.currentTrackIndex) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                        )
                        Text(formatClock(track.duration), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }

    if (showSleep) {
        ModalBottomSheet(onDismissRequest = { showSleep = false }) {
            Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Sleep timer", style = MaterialTheme.typography.titleLarge)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(null to "Off", 15 to "15m", 30 to "30m", 45 to "45m", 60 to "60m").forEach { (mins, label) ->
                        FilterChip(
                            selected = (mins == null && audio.sleepRemainingSec == null),
                            onClick = { audioEngine.setSleepTimerMinutes(mins); showSleep = false },
                            label = { Text(label) },
                        )
                    }
                }
            }
        }
    }
}

private fun formatClock(seconds: Double): String {
    val total = seconds.toLong().coerceAtLeast(0L)
    val h = total / 3600
    val m = (total % 3600) / 60
    val s = total % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}
