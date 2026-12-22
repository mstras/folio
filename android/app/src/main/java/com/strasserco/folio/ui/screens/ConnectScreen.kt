package com.strasserco.folio.ui.screens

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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import com.strasserco.folio.data.LocalSummary
import kotlinx.coroutines.launch

@Composable
fun ConnectScreen(
    localSummary: LocalSummary,
    onUseOnDevice: () -> Unit,
    onProbeServer: suspend (String) -> Result<com.strasserco.folio.data.AuthInfo>,
    onConnectServer: suspend (String, String) -> Result<Unit>,
) {
    val scope = rememberCoroutineScope()
    var serverUrl by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var needsPassword by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    Scaffold { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            Spacer(Modifier.height(16.dp))
            Text("Folio", style = MaterialTheme.typography.headlineLarge, color = MaterialTheme.colorScheme.primary)
            Text(
                "Read from your OPDS libraries and Audiobookshelf — standalone on this device, or connected to your self-hosted Folio server.",
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )

            // On-device card
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(modifier = Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.Smartphone, null, tint = MaterialTheme.colorScheme.primary)
                        Spacer(Modifier.width(10.dp))
                        Text("Use on this device", style = MaterialTheme.typography.titleLarge)
                    }
                    Text(
                        "Connect directly to Calibre-Web, Komga, Kavita, Audiobookshelf, or any OPDS catalog — no Folio server needed. You can move to a server later anytime.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    if (localSummary.sources > 0 || localSummary.books > 0) {
                        Text(
                            "Existing on-device data: ${localSummary.sources} ${if (localSummary.sources == 1) "library" else "libraries"}, ${localSummary.books} ${if (localSummary.books == 1) "book" else "books"}.",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    }
                    Button(onClick = onUseOnDevice, modifier = Modifier.fillMaxWidth()) {
                        Text(if (localSummary.sources > 0 || localSummary.books > 0) "Continue on this device" else "Use on this device")
                    }
                }
            }

            // Self-hosted server card
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(modifier = Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.Cloud, null, tint = MaterialTheme.colorScheme.primary)
                        Spacer(Modifier.width(10.dp))
                        Text("Connect to a Folio server", style = MaterialTheme.typography.titleLarge)
                    }
                    Text(
                        "Sync your reading progress, highlights, and stats across web, iOS, and Android.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedTextField(
                        value = serverUrl,
                        onValueChange = {
                            serverUrl = it
                            needsPassword = false
                            error = null
                        },
                        label = { Text("Server URL") },
                        placeholder = { Text("https://folio.example.com or http://192.168.1.10:8085") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    if (needsPassword) {
                        OutlinedTextField(
                            value = password,
                            onValueChange = { password = it; error = null },
                            label = { Text("Server password") },
                            singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (error != null) {
                        Text(error!!, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                    }
                    OutlinedButton(
                        onClick = {
                            if (busy || serverUrl.isBlank()) return@OutlinedButton
                            scope.launch {
                                busy = true
                                error = null
                                if (!needsPassword) {
                                    val probe = onProbeServer(serverUrl)
                                    probe.onSuccess { auth ->
                                        if (auth.required && !auth.ok) {
                                            needsPassword = true
                                            busy = false
                                        } else {
                                            onConnectServer(serverUrl, "").onFailure { error = it.message }
                                            busy = false
                                        }
                                    }.onFailure {
                                        error = it.message ?: "Couldn't reach Folio server"
                                        busy = false
                                    }
                                } else {
                                    onConnectServer(serverUrl, password).onFailure { error = it.message }
                                    busy = false
                                }
                            }
                        },
                        enabled = !busy && serverUrl.isNotBlank(),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        if (busy) {
                            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                            Spacer(Modifier.width(8.dp))
                        }
                        Text(if (needsPassword) "Sign in" else "Connect")
                    }
                }
            }
        }
    }
}
