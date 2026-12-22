package com.strasserco.folio.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.net.URLEncoder
import java.util.zip.ZipFile

object LocalAi {
    fun isReady(settings: LSettings, secrets: SecretStore): Boolean = when (settings.aiProvider) {
        "gemini" -> secrets.get(SecretStore.GEMINI_KEY).isNotBlank()
        "ollama" -> isValidHttpUrl(settings.ollamaUrl)
        "openai" -> secrets.get(SecretStore.OPENAI_KEY).isNotBlank() && isValidHttpUrl(settings.openaiBase)
        else -> false
    }

    suspend fun complete(
        settings: LSettings,
        secrets: SecretStore,
        system: String,
        prompt: String,
    ): String = withContext(Dispatchers.IO) {
        when (settings.aiProvider) {
            "gemini" -> {
                val key = secrets.get(SecretStore.GEMINI_KEY)
                if (key.isBlank()) throw LocalApiException(400, "Gemini API key not configured")
                val model = settings.geminiModel.ifBlank { "gemini-3.5-flash-lite" }
                val url = "https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$key"
                val body = buildJsonObject {
                    put("systemInstruction", buildJsonObject {
                        put("parts", buildJsonArray { add(buildJsonObject { put("text", system) }) })
                    })
                    put("contents", buildJsonArray {
                        add(buildJsonObject {
                            put("role", "user")
                            put("parts", buildJsonArray { add(buildJsonObject { put("text", prompt) }) })
                        })
                    })
                }.toString()
                val req = Request.Builder().url(url)
                    .post(body.toRequestBody("application/json".toMediaType()))
                    .build()
                OpdsClient.http.newCall(req).execute().use { res ->
                    val raw = res.body?.string().orEmpty()
                    if (!res.isSuccessful) throw LocalApiException(res.code, "Gemini error (${res.code})")
                    val root = FolioJson.parseToJsonElement(raw).jsonObject
                    root["candidates"]?.jsonArray?.firstOrNull()?.jsonObject
                        ?.get("content")?.jsonObject
                        ?.get("parts")?.jsonArray?.firstOrNull()?.jsonObject
                        ?.get("text")?.jsonPrimitive?.contentOrNull
                        ?: throw LocalApiException(500, "Empty response from Gemini")
                }
            }
            "ollama" -> {
                if (!isValidHttpUrl(settings.ollamaUrl)) throw LocalApiException(400, "Ollama URL not configured")
                val base = settings.ollamaUrl.trim().trimEnd('/')
                val body = buildJsonObject {
                    put("model", settings.ollamaModel.ifBlank { "llama3.1:8b" })
                    put("stream", false)
                    put("messages", buildJsonArray {
                        add(buildJsonObject { put("role", "system"); put("content", system) })
                        add(buildJsonObject { put("role", "user"); put("content", prompt) })
                    })
                }.toString()
                val req = Request.Builder().url("$base/api/chat")
                    .post(body.toRequestBody("application/json".toMediaType()))
                    .build()
                OpdsClient.http.newCall(req).execute().use { res ->
                    val raw = res.body?.string().orEmpty()
                    if (!res.isSuccessful) throw LocalApiException(res.code, "Ollama error (${res.code})")
                    val root = FolioJson.parseToJsonElement(raw).jsonObject
                    root["message"]?.jsonObject?.get("content")?.jsonPrimitive?.contentOrNull
                        ?: throw LocalApiException(500, "Empty response from Ollama")
                }
            }
            "openai" -> {
                val key = secrets.get(SecretStore.OPENAI_KEY)
                if (key.isBlank() || !isValidHttpUrl(settings.openaiBase)) {
                    throw LocalApiException(400, "OpenAI-compatible provider not configured")
                }
                val base = settings.openaiBase.trim().trimEnd('/')
                val body = buildJsonObject {
                    put("model", settings.openaiModel.ifBlank { "gpt-4o-mini" })
                    put("messages", buildJsonArray {
                        add(buildJsonObject { put("role", "system"); put("content", system) })
                        add(buildJsonObject { put("role", "user"); put("content", prompt) })
                    })
                }.toString()
                val req = Request.Builder().url("$base/chat/completions")
                    .header("Authorization", "Bearer $key")
                    .post(body.toRequestBody("application/json".toMediaType()))
                    .build()
                OpdsClient.http.newCall(req).execute().use { res ->
                    val raw = res.body?.string().orEmpty()
                    if (!res.isSuccessful) throw LocalApiException(res.code, "OpenAI error (${res.code})")
                    val root = FolioJson.parseToJsonElement(raw).jsonObject
                    root["choices"]?.jsonArray?.firstOrNull()?.jsonObject
                        ?.get("message")?.jsonObject?.get("content")?.jsonPrimitive?.contentOrNull
                        ?: throw LocalApiException(500, "Empty response from AI provider")
                }
            }
            else -> throw LocalApiException(400, "Configure an AI provider in Settings to use this feature.")
        }
    }

    suspend fun defineWord(
        word: String,
        context: String,
        settings: LSettings,
        secrets: SecretStore,
    ): Definition = withContext(Dispatchers.IO) {
        val clean = word.trim().lowercase().replace(Regex("^[^\\p{L}]+|[^\\p{L}]+$"), "")
        if (clean.isEmpty()) throw LocalApiException(400, "No word selected")

        // Try Free Dictionary API first
        runCatching {
            val encoded = URLEncoder.encode(clean, "UTF-8")
            val req = Request.Builder().url("https://api.dictionaryapi.dev/api/v2/entries/en/$encoded").build()
            OpdsClient.http.newCall(req).execute().use { res ->
                if (!res.isSuccessful) return@runCatching null
                val raw = res.body?.string().orEmpty()
                val arr = FolioJson.parseToJsonElement(raw).jsonArray
                val first = arr.firstOrNull()?.jsonObject ?: return@runCatching null
                val phonetic = first["phonetic"]?.jsonPrimitive?.contentOrNull
                    ?: first["phonetics"]?.jsonArray?.firstOrNull()?.jsonObject?.get("text")?.jsonPrimitive?.contentOrNull
                    ?: ""
                val meanings = first["meanings"]?.jsonArray.orEmpty().map { mEl ->
                    val m = mEl.jsonObject
                    val pos = m["partOfSpeech"]?.jsonPrimitive?.contentOrNull ?: ""
                    val defs = m["definitions"]?.jsonArray.orEmpty()
                        .take(3)
                        .mapNotNull { it.jsonObject["definition"]?.jsonPrimitive?.contentOrNull }
                    DefinitionMeaning(partOfSpeech = pos, definitions = defs)
                }.filter { it.definitions.isNotEmpty() }
                if (meanings.isEmpty()) null else Definition(word = clean, source = "Dictionary", phonetic = phonetic, meanings = meanings)
            }
        }.getOrNull()?.let { return@withContext it }

        // Fallback to AI explanation if configured
        if (isReady(settings, secrets)) {
            val prompt = buildString {
                append("Define \"$clean\" concisely in plain English (1-2 short sentences).")
                if (context.isNotBlank()) append("\nSentence context: \"$context\"")
            }
            val answer = complete(settings, secrets, "You are a concise dictionary.", prompt)
            return@withContext Definition(
                word = clean,
                source = "AI",
                phonetic = "",
                meanings = listOf(DefinitionMeaning(partOfSpeech = "in context", definitions = listOf(answer.trim()))),
            )
        }
        throw LocalApiException(404, "No definition found for \"$clean\".")
    }

    /** Extracts plain text up to the reader's approximate reading percentage from an EPUB file. */
    fun extractEpubTextUpTo(epubFile: File, percent: Double, maxChars: Int = 24_000): String {
        if (!epubFile.exists()) return ""
        return runCatching {
            ZipFile(epubFile).use { zip ->
                val htmlEntries = zip.entries().asSequence()
                    .filter { !it.isDirectory }
                    .filter {
                        val n = it.name.lowercase()
                        n.endsWith(".xhtml") || n.endsWith(".html") || n.endsWith(".htm")
                    }
                    .sortedBy { it.name }
                    .toList()
                if (htmlEntries.isEmpty()) return ""
                val cutoff = ((htmlEntries.size * percent.coerceIn(0.05, 1.0)).toInt()).coerceIn(1, htmlEntries.size)
                val sb = StringBuilder()
                for (entry in htmlEntries.take(cutoff)) {
                    val raw = zip.getInputStream(entry).bufferedReader(Charsets.UTF_8).readText()
                    val text = stripHtml(raw)
                    if (text.isNotBlank()) {
                        sb.append(text).append("\n\n")
                        if (sb.length >= maxChars) break
                    }
                }
                sb.toString().take(maxChars)
            }
        }.getOrDefault("")
    }
}
