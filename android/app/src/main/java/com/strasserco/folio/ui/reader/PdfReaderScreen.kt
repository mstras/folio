package com.strasserco.folio.ui.reader

import android.graphics.Bitmap
import android.graphics.Color as AndroidColor
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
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
import androidx.compose.material.icons.filled.DarkMode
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
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.OkResponse
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

private val InvertColorFilter = ColorFilter.colorMatrix(
    ColorMatrix(
        floatArrayOf(
            -1f, 0f, 0f, 0f, 255f,
            0f, -1f, 0f, 0f, 255f,
            0f, 0f, -1f, 0f, 255f,
            0f, 0f, 0f, 1f, 0f,
        )
    )
)

@Composable
fun PdfReaderScreen(
    api: FolioApi,
    book: Book,
    onClose: () -> Unit,
) {
    DownloadGate(api = api, book = book, onClose = onClose) { pdfFile ->
        PdfContent(api = api, book = book, pdfFile = pdfFile, onClose = onClose)
    }
}

@Composable
private fun PdfContent(
    api: FolioApi,
    book: Book,
    pdfFile: File,
    onClose: () -> Unit,
) {
    val flushScope = remember { CoroutineScope(SupervisorJob() + Dispatchers.IO) }
    val startedAtMs = remember { System.currentTimeMillis() }
    val startPercent = remember { book.progress.percent }

    var pfd by remember { mutableStateOf<ParcelFileDescriptor?>(null) }
    var renderer by remember { mutableStateOf<PdfRenderer?>(null) }
    var pageCount by remember { mutableIntStateOf(0) }
    var currentPage by remember { mutableIntStateOf(book.progress.locator.toIntOrNull()?.minus(1)?.coerceAtLeast(0) ?: 0) }
    var pageBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var chromeVisible by remember { mutableStateOf(true) }
    var darkInvert by remember { mutableStateOf(false) }
    var scale by remember { mutableFloatStateOf(1f) }
    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }

    LaunchedEffect(pdfFile) {
        withContext(Dispatchers.IO) {
            runCatching {
                val fd = ParcelFileDescriptor.open(pdfFile, ParcelFileDescriptor.MODE_READ_ONLY)
                val r = PdfRenderer(fd)
                pfd = fd
                renderer = r
                pageCount = r.pageCount
                if (pageCount <= 0) error("This PDF has no pages.")
                currentPage = currentPage.coerceIn(0, (pageCount - 1).coerceAtLeast(0))
            }.onFailure { e ->
                error = e.message ?: "Couldn't open PDF file"
            }
        }
    }

    LaunchedEffect(renderer, currentPage) {
        val r = renderer ?: return@LaunchedEffect
        if (currentPage !in 0 until pageCount) return@LaunchedEffect
        scale = 1f; offsetX = 0f; offsetY = 0f
        val bmp = withContext(Dispatchers.IO) {
            runCatching {
                r.openPage(currentPage).use { page ->
                    val w = (page.width * 2).coerceIn(800, 2200)
                    val h = ((page.height.toFloat() / page.width.coerceAtLeast(1)) * w).toInt().coerceAtLeast(1)
                    Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).apply {
                        eraseColor(AndroidColor.WHITE)
                        page.render(this, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    }
                }
            }.getOrNull()
        }
        pageBitmap = bmp
        val pct = if (pageCount > 1) currentPage.toDouble() / (pageCount - 1).toDouble() else 1.0
        flushScope.launch {
            runCatching {
                api.put<ProgressUpdateBody, OkResponse>(
                    "/api/books/${book.id}/progress",
                    ProgressUpdateBody(
                        locator = (currentPage + 1).toString(),
                        percent = pct,
                        chapterIndex = currentPage,
                        chapterTitle = "Page ${currentPage + 1} of $pageCount",
                    ),
                )
            }
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            val pct = if (pageCount > 1) currentPage.toDouble() / (pageCount - 1).toDouble() else book.progress.percent
            val pageNum = currentPage + 1
            val total = pageCount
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
            runCatching { renderer?.close() }
            runCatching { pfd?.close() }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(if (darkInvert) Color.Black else Color(0xFF1A1B1E)),
    ) {
        when {
            error != null -> {
                Column(
                    Modifier.align(Alignment.Center).padding(24.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(error!!, color = MaterialTheme.colorScheme.error)
                    Spacer(Modifier.height(12.dp))
                    Button(onClick = onClose) { Text("Close") }
                }
            }
            pageBitmap == null -> {
                CircularProgressIndicator(Modifier.align(Alignment.Center))
            }
            else -> {
                Image(
                    bitmap = pageBitmap!!.asImageBitmap(),
                    contentDescription = "Page ${currentPage + 1}",
                    contentScale = ContentScale.Fit,
                    colorFilter = if (darkInvert) InvertColorFilter else null,
                    modifier = Modifier
                        .fillMaxSize()
                        .pointerInput(pageCount, currentPage, scale) {
                            detectTapGestures { pos ->
                                if (scale > 1.05f) {
                                    chromeVisible = !chromeVisible
                                    return@detectTapGestures
                                }
                                val frac = pos.x / size.width
                                when {
                                    frac < 0.28f && currentPage > 0 -> currentPage--
                                    frac > 0.72f && currentPage < pageCount - 1 -> currentPage++
                                    else -> chromeVisible = !chromeVisible
                                }
                            }
                        }
                        .pointerInput(Unit) {
                            detectTransformGestures { _, pan, zoom, _ ->
                                val nextScale = (scale * zoom).coerceIn(1f, 4f)
                                scale = nextScale
                                if (nextScale > 1f) {
                                    offsetX += pan.x
                                    offsetY += pan.y
                                } else {
                                    offsetX = 0f; offsetY = 0f
                                }
                            }
                        }
                        .graphicsLayer(
                            scaleX = scale,
                            scaleY = scale,
                            translationX = offsetX,
                            translationY = offsetY,
                        ),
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
                    IconButton(onClick = { darkInvert = !darkInvert }) {
                        Icon(Icons.Default.DarkMode, "Invert colors", tint = if (darkInvert) MaterialTheme.colorScheme.primary else Color.White)
                    }
                }
            }

            if (pageCount > 1) {
                Surface(
                    color = Color(0xE6141518),
                    contentColor = Color.White,
                    modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                ) {
                    Column(Modifier.navigationBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp)) {
                        Slider(
                            value = currentPage.toFloat(),
                            onValueChange = { currentPage = it.toInt().coerceIn(0, pageCount - 1) },
                            valueRange = 0f..(pageCount - 1).toFloat(),
                        )
                        Text("Page ${currentPage + 1} of $pageCount", style = MaterialTheme.typography.labelSmall)
                    }
                }
            }
        }
    }
}
