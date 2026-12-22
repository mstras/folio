package com.strasserco.folio.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.SerializationStrategy
import kotlinx.serialization.serializer
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.util.concurrent.TimeUnit

sealed class ApiException(message: String) : Exception(message) {
    class Unauthorized : ApiException("Your session expired. Please sign in again.")
    class Server(message: String) : ApiException(message)
}

class FolioApi(
    val baseUrl: String,
    var token: String = "",
    val local: LocalBackend? = null,
    val booksDir: File,
    val cacheDir: File,
) {
    val isLocal: Boolean get() = local != nilLocal

    private val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(25, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .build()

    fun resolveUrl(path: String): String {
        if (path.startsWith("http://") || path.startsWith("https://")) return path
        val cleanBase = baseUrl.trimEnd('/')
        return cleanBase + if (path.startsWith("/")) path else "/$path"
    }

    fun authHeaders(): Map<String, String> =
        if (!isLocal && token.isNotBlank()) mapOf("Authorization" to "Bearer $token") else emptyMap()

    suspend fun <T> send(
        path: String,
        method: String = "GET",
        bodyJson: String? = null,
        deserializer: DeserializationStrategy<T>,
    ): T = withContext(Dispatchers.IO) {
        if (local != null) {
            try {
                val raw = local.handle(method, path, bodyJson)
                return@withContext FolioJson.decodeFromString(deserializer, raw)
            } catch (e: LocalApiException) {
                throw ApiException.Server(e.message)
            }
        }
        val reqBuilder = Request.Builder().url(resolveUrl(path))
        if (token.isNotBlank()) reqBuilder.header("Authorization", "Bearer $token")
        val mediaType = "application/json; charset=utf-8".toMediaType()
        when (method.uppercase()) {
            "GET" -> reqBuilder.get()
            "DELETE" -> if (bodyJson != null) reqBuilder.delete(bodyJson.toRequestBody(mediaType)) else reqBuilder.delete()
            "POST" -> reqBuilder.post((bodyJson ?: "{}").toRequestBody(mediaType))
            "PUT" -> reqBuilder.put((bodyJson ?: "{}").toRequestBody(mediaType))
            "PATCH" -> reqBuilder.patch((bodyJson ?: "{}").toRequestBody(mediaType))
            else -> reqBuilder.method(method, bodyJson?.toRequestBody(mediaType))
        }
        http.newCall(reqBuilder.build()).execute().use { res ->
            val raw = res.body?.string().orEmpty()
            if (res.code == 401) throw ApiException.Unauthorized()
            if (!res.isSuccessful) {
                val msg = runCatching { FolioJson.decodeFromString<ErrorBody>(raw).error }
                    .getOrNull()?.takeIf { it.isNotBlank() }
                    ?: "Server error (${res.code})"
                throw ApiException.Server(msg)
            }
            FolioJson.decodeFromString(deserializer, raw)
        }
    }

    suspend inline fun <reified T> get(path: String): T =
        send(path, "GET", null, serializer())

    suspend inline fun <reified T> delete(path: String): T =
        send(path, "DELETE", null, serializer())

    suspend inline fun <reified Req, reified Res> post(path: String, body: Req): Res =
        send(path, "POST", FolioJson.encodeToString(serializer<Req>(), body), serializer())

    suspend inline fun <reified Req, reified Res> put(path: String, body: Req): Res =
        send(path, "PUT", FolioJson.encodeToString(serializer<Req>(), body), serializer())

    suspend fun rawBytes(path: String): ByteArray = withContext(Dispatchers.IO) {
        if (local != null) {
            try {
                return@withContext local.data(path)
            } catch (e: LocalApiException) {
                throw ApiException.Server(e.message)
            }
        }
        val reqBuilder = Request.Builder().url(resolveUrl(path))
        if (token.isNotBlank()) reqBuilder.header("Authorization", "Bearer $token")
        http.newCall(reqBuilder.build()).execute().use { res ->
            if (res.code == 401) throw ApiException.Unauthorized()
            if (!res.isSuccessful) throw ApiException.Server("Server error (${res.code})")
            res.body?.bytes() ?: ByteArray(0)
        }
    }

    fun localFile(book: Book): File = localFile(book.id, book.format)

    fun localFile(id: String, format: String): File {
        val ext = if (format == "audio") "m4b" else format.ifBlank { "epub" }
        booksDir.mkdirs()
        return File(booksDir, "$id.$ext")
    }

    fun locationsFile(bookId: String): File = File(cacheDir, "loc-$bookId.json")

    fun isDownloaded(book: Book): Boolean {
        val f = localFile(book)
        return f.exists() && f.length() > 0L
    }

    fun removeLocalFile(book: Book) {
        localFile(book).delete()
        locationsFile(book.id).delete()
        File(cacheDir, "pages/${book.id}").deleteRecursively()
    }

    fun downloadedStorageBytes(): Long {
        fun dirSize(f: File): Long =
            if (!f.exists()) 0L
            else if (f.isFile) f.length()
            else f.listFiles()?.sumOf(::dirSize) ?: 0L
        return dirSize(booksDir) + dirSize(File(cacheDir, "pages"))
    }

    fun clearDownloadedBooks() {
        booksDir.listFiles()?.forEach { it.deleteRecursively() }
        File(cacheDir, "pages").deleteRecursively()
    }

    fun clearImageCache() {
        File(cacheDir, "img").deleteRecursively()
    }

    suspend fun download(book: Book, onProgress: (Double) -> Unit): File = withContext(Dispatchers.IO) {
        val dest = localFile(book)
        if (isDownloaded(book)) {
            onProgress(1.0)
            return@withContext dest
        }
        dest.delete()
        if (local != null) {
            local.downloadBook(book.id, dest, onProgress)
            return@withContext dest
        }
        val tmp = File(dest.parentFile, "${dest.name}.tmp")
        try {
            val reqBuilder = Request.Builder().url(resolveUrl("/api/books/${book.id}/file"))
            if (token.isNotBlank()) reqBuilder.header("Authorization", "Bearer $token")
            http.newCall(reqBuilder.build()).execute().use { res ->
                if (res.code == 401) throw ApiException.Unauthorized()
                if (!res.isSuccessful) throw ApiException.Server("Couldn't download book (${res.code})")
                val body = res.body ?: throw ApiException.Server("Empty download response")
                val total = body.contentLength()
                var written = 0L
                body.byteStream().use { input ->
                    FileOutputStream(tmp).use { out ->
                        val buf = ByteArray(16 * 1024)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            out.write(buf, 0, n)
                            written += n
                            if (total > 0) onProgress((written.toDouble() / total.toDouble()).coerceIn(0.0, 0.99))
                        }
                    }
                }
            }
            if (!tmp.renameTo(dest)) {
                tmp.copyTo(dest, overwrite = true)
                tmp.delete()
            }
            onProgress(1.0)
            dest
        } catch (t: Throwable) {
            tmp.delete()
            throw t
        }
    }

    companion object {
        private val nilLocal: LocalBackend? = null

        fun linkOrCopy(oldFile: File, newFile: File) {
            if (oldFile == newFile || !oldFile.exists() || newFile.exists()) return
            newFile.parentFile?.mkdirs()
            val linked = runCatching {
                Files.createLink(newFile.toPath(), oldFile.toPath())
                true
            }.getOrDefault(false)
            if (!linked) {
                runCatching { oldFile.copyTo(newFile, overwrite = false) }
            }
        }
    }
}
