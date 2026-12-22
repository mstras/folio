package com.strasserco.folio.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.strasserco.folio.data.Entry
import com.strasserco.folio.data.Feed
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.Source
import com.strasserco.folio.ui.components.BookCover
import kotlinx.coroutines.launch
import java.net.URLEncoder

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LibraryScreen(
    api: FolioApi,
    cacheGeneration: Int,
    source: Source,
    initialUrl: String?,
    onBack: () -> Unit,
    onSelectEntry: (Entry) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val backStack = remember { mutableStateListOf<Pair<String, String?>>() }
    var currentTitle by remember { mutableStateOf(source.name) }
    var currentUrl by remember { mutableStateOf(initialUrl) }
    var feed by remember { mutableStateOf<Feed?>(null) }
    var loading by remember { mutableStateOf(true) }
    var loadingMore by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun loadFeed(url: String?, refresh: Boolean = false) {
        scope.launch {
            loading = true
            error = null
            runCatching {
                val q = buildString {
                    if (!url.isNullOrBlank()) append("url=${URLEncoder.encode(url, "UTF-8")}")
                    if (refresh) {
                        if (isNotEmpty()) append("&")
                        append("refresh=1")
                    }
                }
                val path = "/api/sources/${source.id}/feed" + if (q.isNotEmpty()) "?$q" else ""
                api.get<Feed>(path)
            }.onSuccess { f ->
                feed = f
                if (!f.title.isNullOrBlank()) currentTitle = f.title
                loading = false
            }.onFailure { e ->
                error = e.message ?: "Couldn't load catalog"
                loading = false
            }
        }
    }

    LaunchedEffect(source.id, currentUrl) {
        loadFeed(currentUrl)
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            title = { Text(currentTitle, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            navigationIcon = {
                IconButton(onClick = {
                    if (backStack.isNotEmpty()) {
                        val (prevTitle, prevUrl) = backStack.removeAt(backStack.lastIndex)
                        currentTitle = prevTitle
                        currentUrl = prevUrl
                    } else {
                        onBack()
                    }
                }) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                }
            },
            actions = {
                IconButton(onClick = { loadFeed(currentUrl, refresh = true) }) {
                    Icon(Icons.Default.Refresh, contentDescription = "Refresh")
                }
            },
        )

        when {
            loading && feed == null -> {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            }
            error != null && feed == null -> {
                Column(
                    Modifier.fillMaxSize().padding(24.dp),
                    verticalArrangement = Arrangement.Center,
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(error!!, color = MaterialTheme.colorScheme.error)
                    Spacer(Modifier.height(12.dp))
                    Button(onClick = { loadFeed(currentUrl, refresh = true) }) { Text("Try again") }
                }
            }
            else -> {
                val currentFeed = feed
                val navEntries = currentFeed?.entries?.filter { !it.isBook }.orEmpty()
                val bookEntries = currentFeed?.entries?.filter { it.isBook }.orEmpty()

                LazyVerticalGrid(
                    columns = GridCells.Adaptive(minSize = 112.dp),
                    contentPadding = PaddingValues(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    if (navEntries.isNotEmpty()) {
                        items(navEntries, span = { GridItemSpan(maxLineSpan) }, key = { "nav:${it.id}:${it.href}" }) { nav ->
                            Card(
                                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        val nextHref = nav.href ?: return@clickable
                                        backStack.add(currentTitle to currentUrl)
                                        currentTitle = nav.title
                                        currentUrl = nextHref
                                    },
                            ) {
                                Row(
                                    modifier = Modifier.padding(14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Icon(Icons.Default.Folder, null, tint = MaterialTheme.colorScheme.primary)
                                    Text(nav.title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                                    Icon(Icons.Default.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }

                    items(bookEntries, key = { "book:${it.id}:${it.bookId}" }) { entry ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onSelectEntry(entry) },
                        ) {
                            BookCover(
                                api = api,
                                path = entry.imagePath,
                                title = entry.title,
                                author = entry.authorLine,
                                cacheGeneration = cacheGeneration,
                                modifier = Modifier.fillMaxWidth(),
                            )
                            Spacer(Modifier.height(6.dp))
                            Text(entry.title, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            if (entry.authorLine.isNotBlank()) {
                                Text(entry.authorLine, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }

                    val nextUrl = currentFeed?.links?.nextUrl
                    if (nextUrl != null) {
                        item(span = { GridItemSpan(maxLineSpan) }) {
                            OutlinedButton(
                                onClick = {
                                    if (loadingMore) return@OutlinedButton
                                    scope.launch {
                                        loadingMore = true
                                        runCatching {
                                            api.get<Feed>("/api/sources/${source.id}/feed?url=${URLEncoder.encode(nextUrl, "UTF-8")}")
                                        }.onSuccess { more ->
                                            feed = currentFeed.copy(
                                                entries = currentFeed.entries + more.entries,
                                                links = more.links,
                                            )
                                        }
                                        loadingMore = false
                                    }
                                },
                                enabled = !loadingMore,
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Text(if (loadingMore) "Loading…" else "Load more")
                            }
                        }
                    }
                }
            }
        }
    }
}
