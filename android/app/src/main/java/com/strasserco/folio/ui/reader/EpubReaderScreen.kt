package com.strasserco.folio.ui.reader

import android.annotation.SuppressLint
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.FormatListBulleted
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.RecordVoiceOver
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.TextFormat
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.webkit.WebViewAssetLoader
import com.strasserco.folio.data.Annotation
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.BookCharacter
import com.strasserco.folio.data.Definition
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.FolioJson
import com.strasserco.folio.data.JobRef
import com.strasserco.folio.data.OkResponse
import com.strasserco.folio.data.RecapJob
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.net.URLEncoder
import java.util.Locale

private data class TocItem(val label: String, val href: String, val depth: Int)
private data class TextSelection(val cfi: String, val text: String)

@Serializable
private data class OpenBookPayload(
    val url: String,
    val locator: String?,
    val locations: String?,
    val prefs: ReaderPrefs,
)

@Serializable
private data class HighlightJsPayload(val id: String, val locator: String, val fill: String)

@Serializable
private data class AnnotationCreateBody(
    val id: String? = null,
    val kind: String,
    val locator: String,
    val text: String,
    val note: String = "",
    val color: String = "amber",
    val chapterTitle: String = "",
)

@Serializable
private data class RecapRequestBody(val percent: Double)

private fun highlightHex(color: String?): String = when (color) {
    "mint" -> "#52b788"
    "sky" -> "#5fa8d3"
    "rose" -> "#e07a9a"
    else -> "#eaa53c"
}

@OptIn(ExperimentalMaterial3Api::class)
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun EpubReaderScreen(
    api: FolioApi,
    book: Book,
    onClose: () -> Unit,
) {
    DownloadGate(api = api, book = book, onClose = onClose) { epubFile ->
        val context = LocalContext.current
        val scope = rememberCoroutineScope()
        val flushScope = remember { CoroutineScope(SupervisorJob() + Dispatchers.IO) }

        var prefs by remember { mutableStateOf(ReaderPrefs.load(context)) }
        var chromeVisible by remember { mutableStateOf(true) }
        var webViewRef by remember { mutableStateOf<WebView?>(null) }
        var toc by remember { mutableStateOf<List<TocItem>>(emptyList()) }
        var annotations by remember { mutableStateOf<List<Annotation>>(emptyList()) }
        var currentCfi by remember { mutableStateOf(book.progress.locator) }
        var currentPercent by remember { mutableDoubleStateOf(book.progress.percent) }
        var currentChapter by remember { mutableStateOf(book.progress.chapterTitle) }
        var currentIndex by remember { mutableStateOf(book.progress.chapterIndex) }
        var currentFrac by remember { mutableDoubleStateOf(book.progress.chapterFraction) }
        var isLoaded by remember { mutableStateOf(false) }
        var readerError by remember { mutableStateOf<String?>(null) }

        var showOverflow by remember { mutableStateOf(false) }
        var showToc by remember { mutableStateOf(false) }
        var showAppearance by remember { mutableStateOf(false) }
        var showAnnotations by remember { mutableStateOf(false) }
        var selection by remember { mutableStateOf<TextSelection?>(null) }
        var noteText by remember { mutableStateOf("") }
        var definition by remember { mutableStateOf<Definition?>(null) }
        var definitionError by remember { mutableStateOf<String?>(null) }
        var aiSheetTitle by remember { mutableStateOf<String?>(null) }
        var aiSheetBody by remember { mutableStateOf<String?>(null) }
        var aiBusy by remember { mutableStateOf(false) }

        // Read-aloud TTS
        var ttsSpeaking by remember { mutableStateOf(false) }
        var ttsSentences by remember { mutableStateOf<List<String>>(emptyList()) }
        var ttsIndex by remember { mutableStateOf(0) }
        var ttsEngine by remember { mutableStateOf<TextToSpeech?>(null) }

        val startedAtMs = remember { System.currentTimeMillis() }
        val startPercent = remember { book.progress.percent }

        fun evalJs(script: String) {
            webViewRef?.post { webViewRef?.evaluateJavascript(script, null) }
        }

        fun speakAt(idx: Int) {
            val items = ttsSentences
            val tts = ttsEngine ?: return
            if (idx >= items.size) {
                evalJs("window.folio && folio.sectionDone()")
                return
            }
            ttsIndex = idx
            evalJs("window.folio && folio.speakIndex($idx)")
            tts.speak(items[idx], TextToSpeech.QUEUE_FLUSH, null, "folio-$idx")
        }

        fun stopTts() {
            ttsSpeaking = false
            ttsEngine?.stop()
            evalJs("window.folio && folio.clearSpeak()")
        }

        DisposableEffect(Unit) {
            var tts: TextToSpeech? = null
            tts = TextToSpeech(context) { status ->
                if (status == TextToSpeech.SUCCESS) {
                    tts?.language = Locale.getDefault()
                    tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                        override fun onStart(utteranceId: String?) {}
                        override fun onDone(utteranceId: String?) {
                            if (ttsSpeaking) {
                                scope.launch(Dispatchers.Main) { speakAt(ttsIndex + 1) }
                            }
                        }
                        @Deprecated("Deprecated in Java")
                        override fun onError(utteranceId: String?) {}
                    })
                }
            }
            ttsEngine = tts
            onDispose {
                tts?.stop()
                tts?.shutdown()
                val cfi = currentCfi
                val pct = currentPercent
                val chIdx = currentIndex
                val chTitle = currentChapter
                val chFrac = currentFrac
                flushScope.launch {
                    if (cfi.isNotBlank()) {
                        runCatching {
                            api.put<ProgressUpdateBody, OkResponse>(
                                "/api/books/${book.id}/progress",
                                ProgressUpdateBody(cfi, pct, chIdx, chTitle, chFrac),
                            )
                        }
                    }
                    logReadingSession(api, book.id, startedAtMs, startPercent, pct)
                }
            }
        }

        LaunchedEffect(book.id) {
            annotations = runCatching { api.get<List<Annotation>>("/api/books/${book.id}/annotations") }.getOrDefault(emptyList())
        }

        fun syncAnnotationsToJs(list: List<Annotation>) {
            for (a in list) {
                if (a.kind == "highlight") {
                    val json = FolioJson.encodeToString(HighlightJsPayload(a.id, a.locator, highlightHex(a.color)))
                    evalJs("window.folio && folio.highlight($json)")
                }
            }
        }

        fun runAiJob(title: String, endpoint: String, parseCharacters: Boolean) {
            aiSheetTitle = title
            aiSheetBody = null
            aiBusy = true
            scope.launch {
                runCatching {
                    val ref = api.post<RecapRequestBody, JobRef>(endpoint, RecapRequestBody(currentPercent))
                    var result: String? = null
                    repeat(60) {
                        delay(1500L)
                        val job = api.get<RecapJob>("/api/recap/${ref.jobId}")
                        when (job.status) {
                            "done" -> { result = job.result ?: ""; return@repeat }
                            "error" -> error(job.error ?: "AI request failed")
                        }
                    }
                    val raw = result ?: error("Timed out waiting for AI response")
                    if (parseCharacters) {
                        runCatching {
                            val list = FolioJson.decodeFromString<List<BookCharacter>>(raw)
                            list.joinToString("\n\n") { c ->
                                buildString {
                                    append(c.name)
                                    if (c.role.isNotBlank()) append(" (${c.role})")
                                    if (c.description.isNotBlank()) append("\n${c.description}")
                                }
                            }
                        }.getOrDefault(raw)
                    } else raw
                }.onSuccess { text ->
                    aiSheetBody = text
                    aiBusy = false
                }.onFailure { e ->
                    aiSheetBody = e.message ?: "Couldn't generate AI response"
                    aiBusy = false
                }
            }
        }

        val assetLoader = remember(epubFile.parentFile) {
            WebViewAssetLoader.Builder()
                .addPathHandler("/assets/", WebViewAssetLoader.AssetsPathHandler(context))
                .addPathHandler("/books/", WebViewAssetLoader.InternalStoragePathHandler(context, epubFile.parentFile ?: context.filesDir))
                .build()
        }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(prefs.bgColor()),
        ) {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    WebView(ctx).apply {
                        setBackgroundColor(android.graphics.Color.TRANSPARENT)
                        settings.javaScriptEnabled = true
                        settings.domStorageEnabled = true
                        settings.allowFileAccess = false
                        settings.allowContentAccess = false
                        webViewClient = object : WebViewClient() {
                            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
                                assetLoader.shouldInterceptRequest(request.url)
                        }
                        addJavascriptInterface(object {
                            @JavascriptInterface
                            fun postMessage(raw: String) {
                                scope.launch(Dispatchers.Main) {
                                    val msg = runCatching { FolioJson.parseToJsonElement(raw).jsonObject }.getOrNull() ?: return@launch
                                    when (msg["type"]?.jsonPrimitive?.contentOrNull) {
                                        "ready" -> {
                                            val locs = api.locationsFile(book.id).takeIf { it.exists() }?.readText()
                                            val payload = OpenBookPayload(
                                                url = "https://appassets.androidplatform.net/books/${epubFile.name}",
                                                locator = book.progress.locator.takeIf { it.isNotBlank() },
                                                locations = locs,
                                                prefs = prefs,
                                            )
                                            evalJs("window.folio.open(${FolioJson.encodeToString(payload)})")
                                        }
                                        "opened" -> {
                                            isLoaded = true
                                            syncAnnotationsToJs(annotations)
                                        }
                                        "toc" -> {
                                            toc = msg["items"]?.jsonArray.orEmpty().mapNotNull { el ->
                                                val o = el.jsonObject
                                                val label = o["label"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
                                                val href = o["href"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
                                                TocItem(label, href, o["depth"]?.jsonPrimitive?.intOrNull ?: 0)
                                            }
                                        }
                                        "locations" -> {
                                            msg["data"]?.jsonPrimitive?.contentOrNull?.let { data ->
                                                flushScope.launch { runCatching { api.locationsFile(book.id).writeText(data) } }
                                            }
                                        }
                                        "relocated" -> {
                                            val cfi = msg["cfi"]?.jsonPrimitive?.contentOrNull ?: ""
                                            val pct = msg["percent"]?.jsonPrimitive?.doubleOrNull ?: currentPercent
                                            val idx = msg["index"]?.jsonPrimitive?.intOrNull ?: currentIndex
                                            val ch = msg["chapterTitle"]?.jsonPrimitive?.contentOrNull ?: currentChapter
                                            val frac = msg["frac"]?.jsonPrimitive?.doubleOrNull ?: currentFrac
                                            currentCfi = cfi
                                            currentPercent = pct
                                            currentIndex = idx
                                            currentChapter = ch
                                            currentFrac = frac
                                            flushScope.launch {
                                                if (cfi.isNotBlank()) {
                                                    runCatching {
                                                        api.put<ProgressUpdateBody, OkResponse>(
                                                            "/api/books/${book.id}/progress",
                                                            ProgressUpdateBody(cfi, pct, idx, ch, frac),
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                        "tap" -> {
                                            if (msg["zone"]?.jsonPrimitive?.contentOrNull == "center") {
                                                chromeVisible = !chromeVisible
                                            }
                                        }
                                        "selected" -> {
                                            val cfi = msg["cfi"]?.jsonPrimitive?.contentOrNull.orEmpty()
                                            val text = msg["text"]?.jsonPrimitive?.contentOrNull.orEmpty()
                                            if (cfi.isNotBlank() && text.isNotBlank()) {
                                                selection = TextSelection(cfi, text)
                                                noteText = ""
                                            }
                                        }
                                        "sentences" -> {
                                            val list = msg["items"]?.jsonArray.orEmpty()
                                                .mapNotNull { it.jsonPrimitive.contentOrNull }
                                            ttsSentences = list
                                            if (list.isNotEmpty() && ttsSpeaking) speakAt(0)
                                            else ttsSpeaking = false
                                        }
                                        "error" -> {
                                            readerError = msg["message"]?.jsonPrimitive?.contentOrNull ?: "Couldn't display EPUB"
                                        }
                                    }
                                }
                            }
                        }, "FolioAndroid")
                        webViewRef = this
                        loadUrl("https://appassets.androidplatform.net/assets/reader/reader.html")
                    }
                },
            )

            if (!isLoaded && readerError == null) {
                CircularProgressIndicator(modifier = Modifier.align(Alignment.Center))
            }

            readerError?.let { err ->
                Surface(
                    color = MaterialTheme.colorScheme.errorContainer,
                    modifier = Modifier.align(Alignment.Center).padding(24.dp),
                ) {
                    Column(Modifier.padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(err, color = MaterialTheme.colorScheme.onErrorContainer)
                        Spacer(Modifier.height(8.dp))
                        Button(onClick = onClose) { Text("Close") }
                    }
                }
            }

            // Top Chrome
            if (chromeVisible) {
                Surface(
                    color = prefs.bgColor().copy(alpha = 0.96f),
                    contentColor = prefs.fgColor(),
                    tonalElevation = 2.dp,
                    modifier = Modifier.align(Alignment.TopCenter).fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.statusBarsPadding().padding(horizontal = 4.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        IconButton(onClick = onClose) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Close") }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(book.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (currentChapter.isNotBlank()) {
                                Text(currentChapter, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis, color = prefs.fgColor().copy(alpha = 0.7f))
                            }
                        }
                        IconButton(onClick = { showToc = true }) { Icon(Icons.AutoMirrored.Filled.FormatListBulleted, "Contents") }
                        IconButton(onClick = { showAppearance = true }) { Icon(Icons.Default.TextFormat, "Appearance") }
                        val bookmarked = annotations.any { it.kind == "bookmark" && it.locator == currentCfi }
                        IconButton(onClick = {
                            if (currentCfi.isBlank()) return@IconButton
                            scope.launch {
                                val existing = annotations.firstOrNull { it.kind == "bookmark" && it.locator == currentCfi }
                                if (existing != null) {
                                    runCatching { api.delete<OkResponse>("/api/annotations/${existing.id}") }
                                        .onSuccess { annotations = annotations.filterNot { it.id == existing.id } }
                                } else {
                                    runCatching {
                                        api.post<AnnotationCreateBody, Annotation>(
                                            "/api/books/${book.id}/annotations",
                                            AnnotationCreateBody(kind = "bookmark", locator = currentCfi, text = currentChapter, chapterTitle = currentChapter),
                                        )
                                    }.onSuccess { annotations = listOf(it) + annotations }
                                }
                            }
                        }) {
                            Icon(if (bookmarked) Icons.Default.Bookmark else Icons.Default.BookmarkBorder, "Bookmark")
                        }
                        Box {
                            IconButton(onClick = { showOverflow = true }) { Icon(Icons.Default.MoreVert, "More") }
                            DropdownMenu(expanded = showOverflow, onDismissRequest = { showOverflow = false }) {
                                DropdownMenuItem(
                                    text = { Text("Highlights & bookmarks") },
                                    onClick = { showOverflow = false; showAnnotations = true },
                                )
                                DropdownMenuItem(
                                    text = { Text(if (ttsSpeaking) "Stop read aloud" else "Read aloud") },
                                    leadingIcon = { Icon(if (ttsSpeaking) Icons.Default.Stop else Icons.Default.RecordVoiceOver, null) },
                                    onClick = {
                                        showOverflow = false
                                        if (ttsSpeaking) stopTts()
                                        else {
                                            ttsSpeaking = true
                                            evalJs("window.folio && folio.sentences()")
                                        }
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Story so far") },
                                    leadingIcon = { Icon(Icons.Default.AutoAwesome, null) },
                                    onClick = { showOverflow = false; runAiJob("Story so far", "/api/books/${book.id}/recap", false) },
                                )
                                DropdownMenuItem(
                                    text = { Text("Characters so far") },
                                    onClick = { showOverflow = false; runAiJob("Characters", "/api/books/${book.id}/characters", true) },
                                )
                            }
                        }
                    }
                }

                // Bottom scrub bar
                Surface(
                    color = prefs.bgColor().copy(alpha = 0.96f),
                    contentColor = prefs.fgColor(),
                    tonalElevation = 2.dp,
                    modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                ) {
                    Column(modifier = Modifier.navigationBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp)) {
                        var sliderPos by remember(currentPercent) { mutableStateOf(currentPercent.toFloat().coerceIn(0f, 1f)) }
                        Slider(
                            value = sliderPos,
                            onValueChange = { sliderPos = it },
                            onValueChangeFinished = { evalJs("window.folio && folio.displayPercent($sliderPos)") },
                        )
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text("${(sliderPos * 100).toInt()}%", style = MaterialTheme.typography.labelSmall)
                            if (ttsSpeaking) {
                                TextButton(onClick = { stopTts() }) { Text("Stop reading aloud") }
                            }
                        }
                    }
                }
            }
        }

        // TOC Sheet
        if (showToc) {
            ModalBottomSheet(onDismissRequest = { showToc = false }) {
                LazyColumn(Modifier.padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
                    item { Text("Contents", style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(bottom = 12.dp)) }
                    items(toc) { item ->
                        Text(
                            text = item.label,
                            style = MaterialTheme.typography.bodyLarge,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    showToc = false
                                    evalJs("window.folio && folio.display(${FolioJson.encodeToString(item.href)})")
                                }
                                .padding(start = (item.depth * 14).dp, top = 12.dp, bottom = 12.dp),
                        )
                    }
                }
            }
        }

        // Appearance Sheet
        if (showAppearance) {
            ModalBottomSheet(onDismissRequest = { showAppearance = false }) {
                Column(
                    Modifier.padding(horizontal = 20.dp).padding(bottom = 28.dp).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    Text("Appearance", style = MaterialTheme.typography.titleLarge)
                    Text("Theme", style = MaterialTheme.typography.labelMedium)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("paper" to "Paper", "sepia" to "Sepia", "dusk" to "Dusk", "night" to "Night", "oled" to "Black").forEach { (k, label) ->
                            FilterChip(
                                selected = prefs.theme == k,
                                onClick = {
                                    prefs = prefs.copy(theme = k)
                                    ReaderPrefs.save(context, prefs)
                                    evalJs("window.folio && folio.setPrefs(${FolioJson.encodeToString(prefs)})")
                                },
                                label = { Text(label) },
                            )
                        }
                    }
                    Text("Font", style = MaterialTheme.typography.labelMedium)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("literata" to "Literata", "atkinson" to "Atkinson", "opendyslexic" to "Dyslexic", "publisher" to "Book").forEach { (k, label) ->
                            FilterChip(
                                selected = prefs.font == k,
                                onClick = {
                                    prefs = prefs.copy(font = k)
                                    ReaderPrefs.save(context, prefs)
                                    evalJs("window.folio && folio.setPrefs(${FolioJson.encodeToString(prefs)})")
                                },
                                label = { Text(label) },
                            )
                        }
                    }
                    Text("Text size: ${prefs.size}%", style = MaterialTheme.typography.labelMedium)
                    Slider(
                        value = prefs.size.toFloat(),
                        onValueChange = {
                            prefs = prefs.copy(size = it.toInt())
                            ReaderPrefs.save(context, prefs)
                            evalJs("window.folio && folio.setPrefs(${FolioJson.encodeToString(prefs)})")
                        },
                        valueRange = 80f..170f,
                    )
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Scrolled mode")
                        Switch(
                            checked = prefs.flow == "scrolled",
                            onCheckedChange = { scrolled ->
                                prefs = prefs.copy(flow = if (scrolled) "scrolled" else "paginated")
                                ReaderPrefs.save(context, prefs)
                                evalJs("window.folio && folio.setPrefs(${FolioJson.encodeToString(prefs)})")
                            },
                        )
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Keep book's own layout")
                        Switch(
                            checked = prefs.publisherStyles,
                            onCheckedChange = { pub ->
                                prefs = prefs.copy(publisherStyles = pub)
                                ReaderPrefs.save(context, prefs)
                                evalJs("window.folio && folio.setPrefs(${FolioJson.encodeToString(prefs)})")
                            },
                        )
                    }
                }
            }
        }

        // Highlights & bookmarks sheet
        if (showAnnotations) {
            ModalBottomSheet(onDismissRequest = { showAnnotations = false }) {
                LazyColumn(Modifier.padding(horizontal = 20.dp).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    item { Text("Highlights & bookmarks", style = MaterialTheme.typography.titleLarge) }
                    if (annotations.isEmpty()) {
                        item { Text("Select text in the book to highlight or add a note.", color = MaterialTheme.colorScheme.onSurfaceVariant) }
                    } else {
                        items(annotations, key = { it.id }) { ann ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        showAnnotations = false
                                        evalJs("window.folio && folio.display(${FolioJson.encodeToString(ann.locator)})")
                                    }
                                    .padding(vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(Modifier.weight(1f)) {
                                    Text(ann.text.ifBlank { ann.chapterTitle ?: "Bookmark" }, style = MaterialTheme.typography.bodyMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
                                    if (!ann.note.isNullOrBlank()) {
                                        Text(ann.note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
                                    }
                                }
                                IconButton(onClick = {
                                    scope.launch {
                                        runCatching { api.delete<OkResponse>("/api/annotations/${ann.id}") }
                                            .onSuccess {
                                                annotations = annotations.filterNot { it.id == ann.id }
                                                evalJs("window.folio && folio.removeHighlight(${FolioJson.encodeToString(ann.locator)})")
                                            }
                                    }
                                }) { Icon(Icons.Default.Delete, "Delete") }
                            }
                        }
                    }
                }
            }
        }

        // Text Selection Dialog (Highlight + Note + Define)
        selection?.let { sel ->
            AlertDialog(
                onDismissRequest = {
                    selection = null
                    evalJs("window.folio && folio.clearSelection()")
                },
                title = { Text("Selection") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text("\"${sel.text}\"", style = MaterialTheme.typography.bodyMedium, maxLines = 4, overflow = TextOverflow.Ellipsis)
                        OutlinedTextField(
                            value = noteText,
                            onValueChange = { noteText = it },
                            label = { Text("Optional note") },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            listOf("amber" to Color(0xFFEAA53C), "mint" to Color(0xFF52B788), "sky" to Color(0xFF5FA8D3), "rose" to Color(0xFFE07A9A)).forEach { (key, col) ->
                                Box(
                                    modifier = Modifier
                                        .size(36.dp)
                                        .clip(CircleShape)
                                        .background(col)
                                        .clickable {
                                            scope.launch {
                                                runCatching {
                                                    api.post<AnnotationCreateBody, Annotation>(
                                                        "/api/books/${book.id}/annotations",
                                                        AnnotationCreateBody(
                                                            kind = "highlight",
                                                            locator = sel.cfi,
                                                            text = sel.text,
                                                            note = noteText,
                                                            color = key,
                                                            chapterTitle = currentChapter,
                                                        ),
                                                    )
                                                }.onSuccess { created ->
                                                    annotations = listOf(created) + annotations
                                                    val js = FolioJson.encodeToString(HighlightJsPayload(created.id, created.locator, highlightHex(created.color)))
                                                    evalJs("window.folio && folio.highlight($js)")
                                                }
                                                selection = null
                                                evalJs("window.folio && folio.clearSelection()")
                                            }
                                        }
                                )
                            }
                        }
                    }
                },
                confirmButton = {
                    if (sel.text.split(Regex("\\s+")).size <= 3) {
                        Button(onClick = {
                            val word = sel.text.trim()
                            selection = null
                            evalJs("window.folio && folio.clearSelection()")
                            scope.launch {
                                definitionError = null
                                runCatching {
                                    api.get<Definition>("/api/define?word=${URLEncoder.encode(word, "UTF-8")}")
                                }.onSuccess { definition = it }
                                    .onFailure { definitionError = it.message ?: "No definition found" }
                            }
                        }) { Text("Define") }
                    }
                },
                dismissButton = {
                    TextButton(onClick = {
                        selection = null
                        evalJs("window.folio && folio.clearSelection()")
                    }) { Text("Close") }
                },
            )
        }

        // Dictionary dialog
        if (definition != null || definitionError != null) {
            AlertDialog(
                onDismissRequest = { definition = null; definitionError = null },
                title = { Text(definition?.word ?: "Dictionary") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        definitionError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                        definition?.let { def ->
                            if (def.phonetic.isNotBlank()) Text(def.phonetic, color = MaterialTheme.colorScheme.primary)
                            def.meanings.forEach { m ->
                                if (m.partOfSpeech.isNotBlank()) Text(m.partOfSpeech, style = MaterialTheme.typography.titleSmall)
                                m.definitions.forEach { d -> Text("• $d", style = MaterialTheme.typography.bodyMedium) }
                            }
                        }
                    }
                },
                confirmButton = { Button(onClick = { definition = null; definitionError = null }) { Text("Done") } },
            )
        }

        // AI Recap / Characters Sheet
        aiSheetTitle?.let { title ->
            ModalBottomSheet(onDismissRequest = { aiSheetTitle = null }) {
                Column(
                    Modifier.padding(horizontal = 20.dp).padding(bottom = 28.dp).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(title, style = MaterialTheme.typography.titleLarge)
                    if (aiBusy) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                            Text("Thinking…")
                        }
                    } else {
                        Text(aiSheetBody.orEmpty(), style = MaterialTheme.typography.bodyLarge)
                    }
                }
            }
        }
    }
}
