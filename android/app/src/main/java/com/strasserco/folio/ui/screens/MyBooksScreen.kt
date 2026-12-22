package com.strasserco.folio.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.ui.components.BookCover

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MyBooksScreen(
    api: FolioApi,
    cacheGeneration: Int,
    refreshKey: Int,
    onSelectBook: (Book) -> Unit,
) {
    val tabs = listOf("reading" to "Reading", "finished" to "Finished", "archived" to "Archived")
    var selectedTab by remember { mutableStateOf("reading") }
    var books by remember { mutableStateOf<List<Book>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }

    LaunchedEffect(selectedTab, api.baseUrl, refreshKey) {
        loading = true
        books = runCatching { api.get<List<Book>>("/api/books?status=$selectedTab") }.getOrDefault(emptyList())
        loading = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(title = { Text("My books", style = MaterialTheme.typography.headlineMedium) })

        SingleChoiceSegmentedButtonRow(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
        ) {
            tabs.forEachIndexed { idx, (key, label) ->
                SegmentedButton(
                    selected = selectedTab == key,
                    onClick = { selectedTab = key },
                    shape = SegmentedButtonDefaults.itemShape(idx, tabs.size),
                ) {
                    Text(label)
                }
            }
        }

        when {
            loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            books.isEmpty() -> Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                Text(
                    when (selectedTab) {
                        "finished" -> "No finished books yet."
                        "archived" -> "No archived books."
                        else -> "No books in progress yet. Open a book from Home or Search to begin."
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            else -> LazyVerticalGrid(
                columns = GridCells.Adaptive(minSize = 112.dp),
                contentPadding = PaddingValues(16.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                items(books, key = { it.id }) { book ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onSelectBook(book) },
                    ) {
                        BookCover(
                            api = api,
                            path = book.coverUrl,
                            title = book.title,
                            author = book.authors,
                            cacheGeneration = cacheGeneration,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Spacer(Modifier.height(6.dp))
                        Text(book.title, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        if (selectedTab == "reading" && book.progress.percent > 0.005) {
                            Spacer(Modifier.height(4.dp))
                            LinearProgressIndicator(
                                progress = { book.progress.percent.toFloat().coerceIn(0f, 1f) },
                                modifier = Modifier.fillMaxWidth().height(3.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}
