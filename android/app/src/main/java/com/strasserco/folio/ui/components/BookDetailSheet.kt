package com.strasserco.folio.ui.components

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CloudDone
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.strasserco.folio.data.Book
import com.strasserco.folio.data.Entry
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.OkResponse
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

@Serializable
private data class BoolFlag(val finished: Boolean? = null, val archived: Boolean? = null)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BookDetailSheet(
    api: FolioApi,
    cacheGeneration: Int,
    entry: Entry? = null,
    book: Book? = null,
    onDismiss: () -> Unit,
    onOpenBook: (Book) -> Unit,
    onPrepareEntry: suspend (Entry) -> Result<Book>,
    onRefresh: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    val title = book?.title ?: entry?.title.orEmpty()
    val authors = book?.authors ?: entry?.authorLine.orEmpty()
    val summary = book?.summary ?: entry?.summary.orEmpty()
    val format = (book?.format ?: entry?.format ?: "epub").lowercase()
    val imagePath = book?.coverUrl?.takeIf { it.isNotBlank() } ?: entry?.imagePath
    val isDownloaded = remember(book) { book != null && api.isDownloaded(book) }
    val cbrBlockedOnDevice = api.isLocal && format == "cbr"

    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                BookCover(
                    api = api,
                    path = imagePath,
                    title = title,
                    author = authors,
                    cacheGeneration = cacheGeneration,
                    modifier = Modifier.width(108.dp),
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(title, style = MaterialTheme.typography.titleLarge)
                    if (authors.isNotBlank()) {
                        Text(authors, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        AssistChip(onClick = {}, label = { Text(format.uppercase()) })
                        if (isDownloaded) {
                            AssistChip(
                                onClick = {},
                                label = { Text("Offline") },
                                leadingIcon = { Icon(Icons.Default.CloudDone, null, Modifier.size(16.dp)) },
                            )
                        }
                    }
                    book?.progress?.percent?.takeIf { it > 0.005 }?.let { pct ->
                        Text(
                            "${(pct * 100).toInt()}% read",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    }
                }
            }

            if (cbrBlockedOnDevice) {
                Card(
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.errorContainer),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.padding(12.dp),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Default.Warning, null, tint = MaterialTheme.colorScheme.onErrorContainer)
                        Text(
                            "CBR comics require a self-hosted Folio server. Convert to CBZ or connect a server to read this title.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onErrorContainer,
                        )
                    }
                }
            }

            if (error != null) {
                Text(error!!, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            }

            Button(
                onClick = {
                    if (busy || cbrBlockedOnDevice) return@Button
                    scope.launch {
                        busy = true
                        error = null
                        val resolved = if (book != null) Result.success(book)
                        else if (entry != null) onPrepareEntry(entry)
                        else Result.failure(IllegalStateException("Missing book"))
                        busy = false
                        resolved.onSuccess { b ->
                            onDismiss()
                            onOpenBook(b)
                        }.onFailure { e ->
                            error = e.message ?: "Couldn't open book"
                        }
                    }
                },
                enabled = !busy && !cbrBlockedOnDevice,
                modifier = Modifier.fillMaxWidth(),
            ) {
                if (busy) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(8.dp))
                } else {
                    Icon(if (format == "audio") Icons.Default.Headphones else Icons.AutoMirrored.Filled.MenuBook, null)
                    Spacer(Modifier.width(8.dp))
                }
                Text(if (format == "audio") "Listen" else if ((book?.progress?.percent ?: 0.0) > 0.01) "Continue reading" else "Read")
            }

            if (book != null) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    val isFinished = (book.finishedAt ?: 0.0) > 0.0
                    OutlinedButton(
                        onClick = {
                            scope.launch {
                                runCatching {
                                    api.post<BoolFlag, Book>("/api/books/${book.id}/finished", BoolFlag(finished = !isFinished))
                                }.onSuccess { onRefresh(); onDismiss() }
                                    .onFailure { error = it.message }
                            }
                        },
                        modifier = Modifier.weight(1f),
                    ) {
                        Icon(Icons.Default.CheckCircle, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(if (isFinished) "Unfinish" else "Finish")
                    }
                    val isArchived = book.archived == true
                    OutlinedButton(
                        onClick = {
                            scope.launch {
                                runCatching {
                                    api.post<BoolFlag, Book>("/api/books/${book.id}/archive", BoolFlag(archived = !isArchived))
                                }.onSuccess { onRefresh(); onDismiss() }
                                    .onFailure { error = it.message }
                            }
                        },
                        modifier = Modifier.weight(1f),
                    ) {
                        Icon(Icons.Default.Archive, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(if (isArchived) "Unarchive" else "Archive")
                    }
                }

                if (isDownloaded) {
                    TextButton(
                        onClick = {
                            api.removeLocalFile(book)
                            onRefresh()
                            onDismiss()
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Icon(Icons.Default.DeleteOutline, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("Remove offline download")
                    }
                }
            }

            if (summary.isNotBlank()) {
                Spacer(Modifier.height(4.dp))
                Text("About", style = MaterialTheme.typography.titleMedium)
                Text(summary, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}
