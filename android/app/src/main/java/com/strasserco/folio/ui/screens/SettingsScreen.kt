package com.strasserco.folio.ui.screens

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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.strasserco.folio.BuildConfig
import com.strasserco.folio.data.AISettings
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.OkResponse
import com.strasserco.folio.data.SecretStore
import com.strasserco.folio.data.ServerSettings
import com.strasserco.folio.data.Source
import com.strasserco.folio.ui.HandoffReport
import com.strasserco.folio.ui.components.CoverBitmapCache
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

@Serializable
private data class SourcePayload(
    val id: Int? = null,
    val name: String,
    val type: String,
    val url: String,
    val username: String = "",
    val password: String = "",
    val recentUrl: String = "",
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    api: FolioApi,
    serverHostLabel: String,
    sources: List<Source>,
    openAddLibraryImmediately: Boolean = false,
    onConsumeAddLibraryFlag: () -> Unit = {},
    onRefresh: () -> Unit,
    onMoveToServer: suspend (String, String, (String) -> Unit) -> HandoffReport,
    onMoveToDevice: suspend ((String) -> Unit) -> HandoffReport,
    onSignOut: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var settings by remember { mutableStateOf<ServerSettings?>(null) }
    var dailyGoal by remember { mutableStateOf("30") }
    var yearlyGoal by remember { mutableStateOf("12") }
    var aiProvider by remember { mutableStateOf("") }
    var geminiKey by remember { mutableStateOf("") }
    var geminiModel by remember { mutableStateOf("gemini-3.5-flash-lite") }
    var ollamaUrl by remember { mutableStateOf("") }
    var ollamaModel by remember { mutableStateOf("llama3.1:8b") }
    var openaiBase by remember { mutableStateOf("https://api.openai.com/v1") }
    var openaiKey by remember { mutableStateOf("") }
    var openaiModel by remember { mutableStateOf("gpt-4o-mini") }
    var statusMsg by remember { mutableStateOf<String?>(null) }
    var storageBytes by remember { mutableStateOf(0L) }

    var editingSource by remember { mutableStateOf<Source?>(null) }
    var showAddSource by remember { mutableStateOf(false) }
    var showHandoffDialog by remember { mutableStateOf(false) }
    var showSignOutConfirm by remember { mutableStateOf(false) }

    LaunchedEffect(openAddLibraryImmediately) {
        if (openAddLibraryImmediately) {
            showAddSource = true
            onConsumeAddLibraryFlag()
        }
    }

    LaunchedEffect(api.baseUrl) {
        storageBytes = api.downloadedStorageBytes()
        runCatching { api.get<ServerSettings>("/api/settings") }.onSuccess { s ->
            settings = s
            dailyGoal = s.dailyGoalMinutes.toString()
            yearlyGoal = s.yearlyGoalBooks.toString()
            s.ai?.let { ai ->
                aiProvider = ai.provider
                geminiKey = ai.geminiKey
                geminiModel = ai.geminiModel
                ollamaUrl = ai.ollamaUrl
                ollamaModel = ai.ollamaModel
                openaiBase = ai.openaiBase
                openaiKey = ai.openaiKey
                openaiModel = ai.openaiModel
            }
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(title = { Text("Settings", style = MaterialTheme.typography.headlineMedium) })

        LazyColumn(
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier.fillMaxSize(),
        ) {
            // Mode & Handoff
            item {
                Card(
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(
                                if (api.isLocal) Icons.Default.Smartphone else Icons.Default.Cloud,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.primary,
                            )
                            Spacer(Modifier.width(10.dp))
                            Column {
                                Text(if (api.isLocal) "On-device mode" else "Folio server", style = MaterialTheme.typography.titleMedium)
                                Text(serverHostLabel, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                        OutlinedButton(
                            onClick = { showHandoffDialog = true },
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text(if (api.isLocal) "Move to a Folio server" else "Move to this device")
                        }
                    }
                }
            }

            // Libraries
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("Libraries", style = MaterialTheme.typography.titleLarge)
                    TextButton(onClick = { showAddSource = true }) {
                        Icon(Icons.Default.Add, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("Add")
                    }
                }
            }

            if (sources.isEmpty()) {
                item {
                    Text("No libraries added yet.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            } else {
                items(sources, key = { it.id }) { src ->
                    Card(
                        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Row(
                            modifier = Modifier.padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(src.name, style = MaterialTheme.typography.titleSmall)
                                Text("${src.typeLabel} • ${src.url}", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            IconButton(onClick = { editingSource = src }) {
                                Icon(Icons.Default.Edit, contentDescription = "Edit")
                            }
                            IconButton(onClick = {
                                scope.launch {
                                    runCatching { api.delete<OkResponse>("/api/sources/${src.id}") }
                                        .onSuccess { onRefresh() }
                                }
                            }) {
                                Icon(Icons.Default.Delete, contentDescription = "Delete")
                            }
                        }
                    }
                }
            }

            // Reading Goals & AI
            item {
                Card(
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text("Reading goals & AI", style = MaterialTheme.typography.titleLarge)
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            OutlinedTextField(
                                value = dailyGoal,
                                onValueChange = { dailyGoal = it.filter(Char::isDigit) },
                                label = { Text("Daily (min)") },
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                singleLine = true,
                                modifier = Modifier.weight(1f),
                            )
                            OutlinedTextField(
                                value = yearlyGoal,
                                onValueChange = { yearlyGoal = it.filter(Char::isDigit) },
                                label = { Text("Yearly (books)") },
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                singleLine = true,
                                modifier = Modifier.weight(1f),
                            )
                        }

                        Text("AI provider (Story so far, Characters, Dictionary)", style = MaterialTheme.typography.labelMedium)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf("" to "Off", "gemini" to "Gemini", "ollama" to "Ollama", "openai" to "OpenAI").forEach { (k, label) ->
                                FilterChip(
                                    selected = aiProvider == k,
                                    onClick = { aiProvider = k },
                                    label = { Text(label) },
                                )
                            }
                        }

                        when (aiProvider) {
                            "gemini" -> {
                                OutlinedTextField(
                                    value = geminiKey,
                                    onValueChange = { geminiKey = it },
                                    label = { Text("Gemini API key") },
                                    singleLine = true,
                                    visualTransformation = PasswordVisualTransformation(),
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                OutlinedTextField(
                                    value = geminiModel,
                                    onValueChange = { geminiModel = it },
                                    label = { Text("Model") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                            "ollama" -> {
                                OutlinedTextField(
                                    value = ollamaUrl,
                                    onValueChange = { ollamaUrl = it },
                                    label = { Text("Ollama URL") },
                                    placeholder = { Text("http://192.168.1.10:11434") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                OutlinedTextField(
                                    value = ollamaModel,
                                    onValueChange = { ollamaModel = it },
                                    label = { Text("Model") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                            "openai" -> {
                                OutlinedTextField(
                                    value = openaiBase,
                                    onValueChange = { openaiBase = it },
                                    label = { Text("Base URL") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                OutlinedTextField(
                                    value = openaiKey,
                                    onValueChange = { openaiKey = it },
                                    label = { Text("API key") },
                                    singleLine = true,
                                    visualTransformation = PasswordVisualTransformation(),
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                OutlinedTextField(
                                    value = openaiModel,
                                    onValueChange = { openaiModel = it },
                                    label = { Text("Model") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }

                        Button(
                            onClick = {
                                scope.launch {
                                    statusMsg = null
                                    val payload = ServerSettings(
                                        dailyGoalMinutes = dailyGoal.toIntOrNull()?.coerceIn(5, 600) ?: 30,
                                        yearlyGoalBooks = yearlyGoal.toIntOrNull()?.coerceIn(1, 500) ?: 12,
                                        recapMode = settings?.recapMode ?: "offer",
                                        recapMinBreakHours = settings?.recapMinBreakHours ?: 12.0,
                                        ai = AISettings(
                                            provider = aiProvider,
                                            geminiKey = geminiKey,
                                            geminiModel = geminiModel,
                                            ollamaUrl = ollamaUrl,
                                            ollamaModel = ollamaModel,
                                            openaiBase = openaiBase,
                                            openaiKey = openaiKey,
                                            openaiModel = openaiModel,
                                        ),
                                    )
                                    runCatching { api.put<ServerSettings, ServerSettings>("/api/settings", payload) }
                                        .onSuccess {
                                            settings = it
                                            statusMsg = "Settings saved."
                                            onRefresh()
                                        }
                                        .onFailure { statusMsg = it.message ?: "Couldn't save settings" }
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text("Save settings")
                        }
                        statusMsg?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary) }
                    }
                }
            }

            // Storage management
            item {
                Card(
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text("Storage", style = MaterialTheme.typography.titleLarge)
                        Text(
                            "Offline books & comic cache: ${formatBytes(storageBytes)}",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                            OutlinedButton(
                                onClick = {
                                    api.clearDownloadedBooks()
                                    storageBytes = api.downloadedStorageBytes()
                                    onRefresh()
                                },
                                modifier = Modifier.weight(1f),
                            ) {
                                Text("Remove downloads")
                            }
                            OutlinedButton(
                                onClick = {
                                    api.clearImageCache()
                                    CoverBitmapCache.clear()
                                },
                                modifier = Modifier.weight(1f),
                            ) {
                                Text("Clear covers")
                            }
                        }
                    }
                }
            }

            // Sign out / Change setup
            item {
                OutlinedButton(
                    onClick = { showSignOutConfirm = true },
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(if (api.isLocal) "Switch setup" else "Sign out")
                }
                Spacer(Modifier.height(12.dp))
                Text(
                    "Folio ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }

    if (showAddSource || editingSource != null) {
        SourceEditorDialog(
            api = api,
            initial = editingSource,
            onDismiss = { showAddSource = false; editingSource = null },
            onSaved = { showAddSource = false; editingSource = null; onRefresh() },
        )
    }

    if (showHandoffDialog) {
        HandoffDialog(
            isLocal = api.isLocal,
            onDismiss = { showHandoffDialog = false },
            onMoveToServer = onMoveToServer,
            onMoveToDevice = onMoveToDevice,
        )
    }

    if (showSignOutConfirm) {
        AlertDialog(
            onDismissRequest = { showSignOutConfirm = false },
            title = { Text(if (api.isLocal) "Switch setup?" else "Sign out of Folio server?") },
            text = {
                Text(
                    if (api.isLocal) "Your on-device libraries and reading history stay saved on this device."
                    else "You can sign back in anytime, or switch to on-device mode."
                )
            },
            confirmButton = {
                Button(onClick = {
                    showSignOutConfirm = false
                    CoverBitmapCache.clear()
                    onSignOut()
                }) { Text(if (api.isLocal) "Switch" else "Sign out") }
            },
            dismissButton = { TextButton(onClick = { showSignOutConfirm = false }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun SourceEditorDialog(
    api: FolioApi,
    initial: Source?,
    onDismiss: () -> Unit,
    onSaved: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf(initial?.name ?: "") }
    var type by remember { mutableStateOf(initial?.type ?: "calibre-web") }
    var url by remember { mutableStateOf(initial?.url ?: "") }
    var username by remember { mutableStateOf(initial?.username ?: "") }
    var password by remember { mutableStateOf(if (initial?.hasPassword == true) SecretStore.MASK else "") }
    var recentUrl by remember { mutableStateOf(initial?.recentUrl ?: "") }
    var busy by remember { mutableStateOf(false) }
    var testMessage by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    val types = listOf(
        "calibre-web" to "Calibre-Web",
        "audiobookshelf" to "Audiobookshelf",
        "komga" to "Komga",
        "kavita" to "Kavita",
        "calibre" to "Calibre",
        "opds" to "OPDS",
    )

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (initial == null) "Add library" else "Edit library") },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                OutlinedTextField(value = name, onValueChange = { name = it }, label = { Text("Name") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    types.take(3).forEach { (k, l) ->
                        FilterChip(selected = type == k, onClick = { type = k }, label = { Text(l) })
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    types.drop(3).forEach { (k, l) ->
                        FilterChip(selected = type == k, onClick = { type = k }, label = { Text(l) })
                    }
                }
                OutlinedTextField(
                    value = url,
                    onValueChange = { url = it; testMessage = null; error = null },
                    label = { Text(if (type == "audiobookshelf") "Audiobookshelf URL" else "OPDS URL") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    modifier = Modifier.fillMaxWidth(),
                )
                if (type != "audiobookshelf") {
                    OutlinedTextField(value = username, onValueChange = { username = it }, label = { Text("Username (optional)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                }
                OutlinedTextField(
                    value = password,
                    onValueChange = { password = it },
                    label = { Text(if (type == "audiobookshelf") "API token" else "Password (optional)") },
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth(),
                )
                if (type != "audiobookshelf") {
                    OutlinedTextField(value = recentUrl, onValueChange = { recentUrl = it }, label = { Text("Recently added URL (optional)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                }

                OutlinedButton(
                    onClick = {
                        if (busy) return@OutlinedButton
                        scope.launch {
                            busy = true; error = null; testMessage = null
                            runCatching {
                                api.post<SourcePayload, OkResponse>(
                                    "/api/sources/test",
                                    SourcePayload(initial?.id, name.ifBlank { "Test" }, type, url, username, password, recentUrl),
                                )
                            }.onSuccess { testMessage = "Connection succeeded!" }
                                .onFailure { error = it.message ?: "Connection failed" }
                            busy = false
                        }
                    },
                    enabled = !busy && url.isNotBlank(),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(if (busy) "Testing…" else "Test connection")
                }

                testMessage?.let { Text(it, color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.bodySmall) }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
            }
        },
        confirmButton = {
            Button(
                onClick = {
                    if (busy) return@Button
                    scope.launch {
                        busy = true; error = null
                        val payload = SourcePayload(initial?.id, name, type, url, username, password, recentUrl)
                        val res = runCatching {
                            if (initial == null) api.post<SourcePayload, Source>("/api/sources", payload)
                            else api.put<SourcePayload, Source>("/api/sources/${initial.id}", payload)
                        }
                        busy = false
                        res.onSuccess { onSaved() }.onFailure { error = it.message ?: "Couldn't save library" }
                    }
                },
                enabled = !busy && name.isNotBlank() && url.isNotBlank(),
            ) { Text("Save") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

@Composable
private fun HandoffDialog(
    isLocal: Boolean,
    onDismiss: () -> Unit,
    onMoveToServer: suspend (String, String, (String) -> Unit) -> HandoffReport,
    onMoveToDevice: suspend ((String) -> Unit) -> HandoffReport,
) {
    val scope = rememberCoroutineScope()
    var serverUrl by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var progressText by remember { mutableStateOf("") }
    var report by remember { mutableStateOf<HandoffReport?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text(if (isLocal) "Move to a Folio server" else "Move to this device") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                val rep = report
                if (rep != null) {
                    Text(
                        if (rep.switched) "Migration complete! Copied ${rep.sourcesCopied} libraries, ${rep.booksCopied} books, ${rep.sessionsCopied} sessions, and ${rep.annotationsCopied} highlights."
                        else "Migration did not switch modes due to errors.",
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    if (rep.errors.isNotEmpty()) {
                        Text(rep.errors.joinToString("\n"), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                    }
                } else {
                    Text(
                        if (isLocal) "Copies your libraries, books, progress, highlights, and reading history to a self-hosted Folio server, then switches to it."
                        else "Exports your libraries, books, progress, highlights, and reading history from your Folio server onto this device, then switches to standalone on-device mode.",
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    if (isLocal) {
                        OutlinedTextField(
                            value = serverUrl,
                            onValueChange = { serverUrl = it; error = null },
                            label = { Text("Folio server URL") },
                            placeholder = { Text("https://folio.example.com") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedTextField(
                            value = password,
                            onValueChange = { password = it },
                            label = { Text("Server password (if required)") },
                            singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (busy) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                            Text(progressText, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                    error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                }
            }
        },
        confirmButton = {
            if (report != null) {
                Button(onClick = onDismiss) { Text("Done") }
            } else {
                Button(
                    onClick = {
                        if (busy) return@Button
                        scope.launch {
                            busy = true; error = null
                            runCatching {
                                if (isLocal) onMoveToServer(serverUrl, password) { progressText = it }
                                else onMoveToDevice { progressText = it }
                            }.onSuccess { report = it }
                                .onFailure { error = it.message ?: "Migration failed" }
                            busy = false
                        }
                    },
                    enabled = !busy && (!isLocal || serverUrl.isNotBlank()),
                ) { Text(if (isLocal) "Move to server" else "Move to device") }
            }
        },
        dismissButton = {
            if (!busy && report == null) {
                TextButton(onClick = onDismiss) { Text("Cancel") }
            }
        },
    )
}

private fun formatBytes(bytes: Long): String {
    if (bytes < 1024L) return "$bytes B"
    val kb = bytes / 1024.0
    if (kb < 1024.0) return "%.1f KB".format(kb)
    val mb = kb / 1024.0
    if (mb < 1024.0) return "%.1f MB".format(mb)
    return "%.2f GB".format(mb / 1024.0)
}
