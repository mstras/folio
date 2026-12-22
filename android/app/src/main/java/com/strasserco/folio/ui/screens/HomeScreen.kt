package com.strasserco.folio.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.Entry
import com.strasserco.folio.data.Source
import com.strasserco.folio.data.formatMinutes
import com.strasserco.folio.ui.AppUiState
import com.strasserco.folio.ui.components.BookCover

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeScreen(
    state: AppUiState,
    onRefresh: (Boolean) -> Unit,
    onDismissError: () -> Unit,
    onOpenBook: (Book) -> Unit,
    onSelectBook: (Book) -> Unit,
    onSelectEntry: (Entry) -> Unit,
    onOpenSource: (Source, String?) -> Unit,
    onAddLibrary: () -> Unit,
) {
    val api = state.api ?: return

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            title = { Text("Folio", style = MaterialTheme.typography.headlineMedium) },
            actions = {
                state.stats?.let { st ->
                    Text(
                        "${formatMinutes(st.today.minutes)} / ${formatMinutes(st.today.goal)}",
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.padding(end = 4.dp),
                    )
                }
                IconButton(onClick = { onRefresh(true) }) {
                    Icon(Icons.Default.Refresh, contentDescription = "Refresh")
                }
            },
        )

        PullToRefreshBox(
            isRefreshing = state.isRefreshing,
            onRefresh = { onRefresh(true) },
            modifier = Modifier.fillMaxSize(),
        ) {
            LazyColumn(
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                if (!state.error.isNullOrBlank()) {
                    item {
                        Card(
                            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.errorContainer),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Row(
                                modifier = Modifier.padding(12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    state.error,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onErrorContainer,
                                    modifier = Modifier.weight(1f),
                                )
                                TextButton(onClick = { onRefresh(true) }) { Text("Retry") }
                                IconButton(onClick = onDismissError, modifier = Modifier.size(32.dp)) {
                                    Icon(Icons.Default.Close, "Dismiss", tint = MaterialTheme.colorScheme.onErrorContainer)
                                }
                            }
                        }
                    }
                }

                // Empty state CTA when no libraries are configured yet
                if (state.sources.isEmpty() && state.reading.isEmpty() && !state.isRefreshing) {
                    item {
                        Card(
                            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Column(
                                modifier = Modifier.padding(24.dp),
                                verticalArrangement = Arrangement.spacedBy(12.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Icon(
                                    Icons.AutoMirrored.Filled.MenuBook,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.size(44.dp),
                                )
                                Text("Add your first library", style = MaterialTheme.typography.titleLarge)
                                Text(
                                    "Connect Calibre-Web, Calibre, Komga, Kavita, Audiobookshelf, or any OPDS catalog to start reading.",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                                Button(onClick = onAddLibrary) {
                                    Icon(Icons.Default.Add, null)
                                    Spacer(Modifier.width(6.dp))
                                    Text("Add library")
                                }
                            }
                        }
                    }
                }

                // Continue reading hero
                val hero = state.reading.firstOrNull()
                if (hero != null) {
                    item {
                        Text("Continue reading", style = MaterialTheme.typography.titleLarge)
                        Spacer(Modifier.height(10.dp))
                        Card(
                            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onOpenBook(hero) },
                        ) {
                            Row(
                                modifier = Modifier.padding(16.dp),
                                horizontalArrangement = Arrangement.spacedBy(16.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                BookCover(
                                    api = api,
                                    path = hero.coverUrl,
                                    title = hero.title,
                                    author = hero.authors,
                                    cacheGeneration = state.cacheGeneration,
                                    modifier = Modifier.width(96.dp),
                                )
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Text(hero.title, style = MaterialTheme.typography.titleLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    if (hero.authors.isNotBlank()) {
                                        Text(hero.authors, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    if (hero.progress.chapterTitle.isNotBlank()) {
                                        Text(hero.progress.chapterTitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    LinearProgressIndicator(
                                        progress = { hero.progress.percent.toFloat().coerceIn(0f, 1f) },
                                        modifier = Modifier.fillMaxWidth().height(5.dp),
                                    )
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Button(onClick = { onOpenBook(hero) }) {
                                            Icon(if (hero.format == "audio") Icons.Default.Headphones else Icons.AutoMirrored.Filled.MenuBook, null, Modifier.size(16.dp))
                                            Spacer(Modifier.width(6.dp))
                                            Text(if (hero.format == "audio") "Listen" else "Continue")
                                        }
                                        TextButton(onClick = { onSelectBook(hero) }) {
                                            Text("Details")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // More in progress
                val moreReading = state.reading.drop(1)
                if (moreReading.isNotEmpty()) {
                    item {
                        Text("Keep reading", style = MaterialTheme.typography.titleLarge)
                        Spacer(Modifier.height(10.dp))
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            items(moreReading, key = { it.id }) { book ->
                                Column(
                                    modifier = Modifier
                                        .width(104.dp)
                                        .clickable { onSelectBook(book) },
                                ) {
                                    BookCover(
                                        api = api,
                                        path = book.coverUrl,
                                        title = book.title,
                                        author = book.authors,
                                        cacheGeneration = state.cacheGeneration,
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                    Spacer(Modifier.height(6.dp))
                                    Text(book.title, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    Text("${(book.progress.percent * 100).toInt()}%", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary)
                                }
                            }
                        }
                    }
                }

                // Recently added
                if (state.recent.isNotEmpty()) {
                    item {
                        Text("Recently added", style = MaterialTheme.typography.titleLarge)
                        Spacer(Modifier.height(10.dp))
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            items(state.recent, key = { "${it.sourceId}:${it.id}" }) { entry ->
                                Column(
                                    modifier = Modifier
                                        .width(108.dp)
                                        .clickable { onSelectEntry(entry) },
                                ) {
                                    BookCover(
                                        api = api,
                                        path = entry.imagePath,
                                        title = entry.title,
                                        author = entry.authorLine,
                                        cacheGeneration = state.cacheGeneration,
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                    Spacer(Modifier.height(6.dp))
                                    Text(entry.title, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    if (!entry.sourceName.isNullOrBlank()) {
                                        Text(entry.sourceName, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                            }
                        }
                    }
                }

                // Libraries
                if (state.sources.isNotEmpty()) {
                    item {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("Libraries", style = MaterialTheme.typography.titleLarge)
                            TextButton(onClick = onAddLibrary) { Text("Manage") }
                        }
                    }
                    items(state.sources, key = { it.id }) { src ->
                        Card(
                            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onOpenSource(src, null) },
                        ) {
                            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(src.name, style = MaterialTheme.typography.titleMedium)
                                        Text(src.typeLabel, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                    TextButton(onClick = { onOpenSource(src, null) }) { Text("Browse") }
                                }
                                if (!src.shortcuts.isNullOrEmpty()) {
                                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        items(src.shortcuts) { sc ->
                                            AssistChip(
                                                onClick = { onOpenSource(src, sc.href) },
                                                label = { Text(sc.title) },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
