package com.strasserco.folio.ui.reader

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.ComicPage
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.OkResponse
import com.strasserco.folio.data.PagesResponse
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun ComicReaderScreen(
    api: FolioApi,
    book: Book,
    onClose: () -> Unit,
) {
    val flushScope = remember { CoroutineScope(SupervisorJob() + Dispatchers.IO) }
    val startedAtMs = remember { System.currentTimeMillis() }
    val startPercent = remember { book.progress.percent }

    var pages by remember { mutableStateOf<List<ComicPage>>(emptyList()) }
    var currentPage by remember { mutableIntStateOf(book.progress.locator.toIntOrNull()?.minus(1)?.coerceAtLeast(0) ?: 0) }
    var pageBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var chromeVisible by remember { mutableStateOf(true) }
    var rightToLeft by remember { mutableStateOf(false) }

    LaunchedEffect(book.id) {
        loading = true
        error = null
        runCatching { api.get<PagesResponse>("/api/books/${book.id}/pages") }
            .onSuccess { res ->
                pages = res.pages
                if (pages.isEmpty()) error = "No pages found in this comic."
                else currentPage = currentPage.coerceIn(0, pages.size - 1)
                loading = false
            }
            .onFailure { e ->
                error = e.message ?: "Couldn't load comic pages"
                loading = false
            }
    }

    LaunchedEffect(pages, currentPage) {
        val page = pages.getOrNull(currentPage) ?: return@LaunchedEffect
        val bmp = withContext(Dispatchers.IO) {
            runCatching {
                val bytes = api.rawBytes(page.url)
                val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
                var sample = 1
                while (opts.outWidth / sample > 2200 || opts.outHeight / sample > 2600) sample *= 2
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
            }.getOrNull()
        }
        pageBitmap = bmp
        val pct = if (pages.size > 1) currentPage.toDouble() / (pages.size - 1).toDouble() else 1.0
        flushScope.launch {
            runCatching {
                api.put<ProgressUpdateBody, OkResponse>(
                    "/api/books/${book.id}/progress",
                    ProgressUpdateBody(
                        locator = (currentPage + 1).toString(),
                        percent = pct,
                        chapterIndex = currentPage,
                        chapterTitle = "Page ${currentPage + 1} of ${pages.size}",
                    ),
                )
            }
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            val total = pages.size
            val pct = if (total > 1) currentPage.toDouble() / (total - 1).toDouble() else book.progress.percent
            val pageNum = currentPage + 1
            flushScope.launch {
                if (total > 0) {
                    runCatching {
                        api.put<ProgressUpdateBody, OkResponse>(
                            "/api/books/${book.id}/progress",
                            ProgressUpdateBody(pageNum.toString(), pct, currentPage, "Page $pageNum of $total"),
                        )
                    }
                }
                logReadingSession(api, book.id, startedAtMs, startPercent, pct)
            }
        }
    }

    Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
        when {
            loading -> CircularProgressIndicator(Modifier.align(Alignment.Center))
            error != null -> Column(
                Modifier.align(Alignment.Center).padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(error!!, color = MaterialTheme.colorScheme.error)
                Spacer(Modifier.height(12.dp))
                Button(onClick = onClose) { Text("Close") }
            }
            pageBitmap != null -> {
                Image(
                    bitmap = pageBitmap!!.asImageBitmap(),
                    contentDescription = "Page ${currentPage + 1}",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .fillMaxSize()
                        .pointerInput(pages.size, currentPage, rightToLeft) {
                            detectTapGestures { pos ->
                                val frac = pos.x / size.width
                                val stepNext = if (rightToLeft) frac < 0.28f else frac > 0.72f
                                val stepPrev = if (rightToLeft) frac > 0.72f else frac < 0.28f
                                when {
                                    stepNext && currentPage < pages.size - 1 -> currentPage++
                                    stepPrev && currentPage > 0 -> currentPage--
                                    else -> chromeVisible = !chromeVisible
                                }
                            }
                        },
                )
            }
        }

        if (chromeVisible) {
            Surface(
                color = Color(0xE6141518),
                contentColor = Color.White,
                modifier = Modifier.align(Alignment.TopCenter).fillMaxWidth(),
            ) {
                Row(
                    modifier = Modifier.statusBarsPadding().padding(horizontal = 4.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = onClose) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Close") }
                    Text(book.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    IconButton(onClick = { rightToLeft = !rightToLeft }) {
                        Icon(Icons.Default.SwapHoriz, "Toggle manga RTL", tint = if (rightToLeft) MaterialTheme.colorScheme.primary else Color.White)
                    }
                }
            }

            if (pages.size > 1) {
                Surface(
                    color = Color(0xE6141518),
                    contentColor = Color.White,
                    modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                ) {
                    Column(Modifier.navigationBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp)) {
                        Slider(
                            value = currentPage.toFloat(),
                            onValueChange = { currentPage = it.toInt().coerceIn(0, pages.size - 1) },
                            valueRange = 0f..(pages.size - 1).toFloat(),
                        )
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text("Page ${currentPage + 1} of ${pages.size}", style = MaterialTheme.typography.labelSmall)
                            Text(if (rightToLeft) "RTL (Manga)" else "LTR", style = MaterialTheme.typography.labelSmall)
                        }
                    }
                }
            }
        }
    }
}
