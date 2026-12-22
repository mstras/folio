package com.strasserco.folio.ui.reader

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.OkResponse
import com.strasserco.folio.data.todayKey
import kotlinx.serialization.Serializable
import java.io.File

@Serializable
data class ReaderPrefs(
    val theme: String = "paper",
    val font: String = "literata",
    val size: Int = 105,
    val lineHeight: Double = 1.6,
    val justify: Boolean = true,
    val flow: String = "paginated",
    val spread: String = "auto",
    val publisherStyles: Boolean = false,
) {
    fun bgColor(): Color = when (theme) {
        "sepia" -> Color(0xFFF3E9D2)
        "dusk" -> Color(0xFF20222A)
        "night" -> Color(0xFF121316)
        "oled" -> Color(0xFF000000)
        else -> Color(0xFFFBF8F1)
    }

    fun fgColor(): Color = when (theme) {
        "sepia" -> Color(0xFF3F3121)
        "dusk" -> Color(0xFFDCD6CB)
        "night" -> Color(0xFFCDC6B8)
        "oled" -> Color(0xFFB4AD9F)
        else -> Color(0xFF24211C)
    }

    val isDark: Boolean get() = theme in setOf("dusk", "night", "oled")

    companion object {
        fun load(context: Context): ReaderPrefs {
            val p = context.getSharedPreferences("folio_reader_prefs", Context.MODE_PRIVATE)
            return ReaderPrefs(
                theme = p.getString("theme", "paper") ?: "paper",
                font = p.getString("font", "literata") ?: "literata",
                size = p.getInt("size", 105),
                lineHeight = p.getFloat("lineHeight", 1.6f).toDouble(),
                justify = p.getBoolean("justify", true),
                flow = p.getString("flow", "paginated") ?: "paginated",
                spread = p.getString("spread", "auto") ?: "auto",
                publisherStyles = p.getBoolean("publisherStyles", false),
            )
        }

        fun save(context: Context, prefs: ReaderPrefs) {
            context.getSharedPreferences("folio_reader_prefs", Context.MODE_PRIVATE).edit()
                .putString("theme", prefs.theme)
                .putString("font", prefs.font)
                .putInt("size", prefs.size)
                .putFloat("lineHeight", prefs.lineHeight.toFloat())
                .putBoolean("justify", prefs.justify)
                .putString("flow", prefs.flow)
                .putString("spread", prefs.spread)
                .putBoolean("publisherStyles", prefs.publisherStyles)
                .apply()
        }
    }
}

@Serializable
data class ProgressUpdateBody(
    val locator: String,
    val percent: Double,
    val chapterIndex: Int = 0,
    val chapterTitle: String = "",
    val chapterFraction: Double = 0.0,
)

@Serializable
data class SessionLogBody(
    val bookId: String,
    val day: String,
    val startedAt: Double,
    val seconds: Int,
    val pages: Int = 0,
    val percentStart: Double = 0.0,
    val percentEnd: Double = 0.0,
    val mode: String = "read",
)

suspend fun logReadingSession(
    api: FolioApi,
    bookId: String,
    startedAtMs: Long,
    percentStart: Double,
    percentEnd: Double,
    mode: String = "read",
) {
    val sec = ((System.currentTimeMillis() - startedAtMs) / 1000L).toInt()
    if (sec < 10) return
    runCatching {
        api.post<SessionLogBody, OkResponse>(
            "/api/sessions",
            SessionLogBody(
                bookId = bookId,
                day = todayKey(),
                startedAt = startedAtMs.toDouble(),
                seconds = sec,
                percentStart = percentStart,
                percentEnd = percentEnd,
                mode = mode,
            ),
        )
    }
}

@Composable
fun DownloadGate(
    api: FolioApi,
    book: Book,
    onClose: () -> Unit,
    content: @Composable (File) -> Unit,
) {
    var file by remember(book.id) { mutableStateOf(if (api.isDownloaded(book)) api.localFile(book) else null) }
    var progress by remember(book.id) { mutableDoubleStateOf(0.0) }
    var error by remember(book.id) { mutableStateOf<String?>(null) }
    var attempt by remember(book.id) { mutableIntStateOf(0) }

    LaunchedEffect(book.id, attempt) {
        if (file != null) return@LaunchedEffect
        error = null
        progress = 0.0
        runCatching {
            api.download(book) { p -> progress = p }
        }.onSuccess { downloaded ->
            file = downloaded
        }.onFailure { e ->
            if (e !is kotlinx.coroutines.CancellationException) {
                error = e.message ?: "Download failed"
            }
        }
    }

    val ready = file
    if (ready != null) {
        content(ready)
    } else {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(28.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(book.title, style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(14.dp))
            if (error != null) {
                Text(error!!, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
                Spacer(Modifier.height(16.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(onClick = onClose) { Text("Close") }
                    Button(onClick = { attempt++ }) { Text("Try again") }
                }
            } else {
                Text(
                    if (progress > 0.0) "Downloading… ${(progress * 100).toInt()}%" else "Downloading book…",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(12.dp))
                LinearProgressIndicator(
                    progress = { progress.toFloat().coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth(0.75f),
                )
                Spacer(Modifier.height(18.dp))
                OutlinedButton(onClick = onClose) { Text("Cancel") }
            }
        }
    }
}
