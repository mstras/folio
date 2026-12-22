package com.strasserco.folio

import android.app.Application
import com.strasserco.folio.audio.AudioEngine
import com.strasserco.folio.data.AndroidSecretStore
import com.strasserco.folio.data.LocalBackend
import com.strasserco.folio.data.LocalStore
import com.strasserco.folio.data.SecretStore
import java.io.File

class FolioApplication : Application() {
    lateinit var secrets: SecretStore
        private set
    lateinit var localBackend: LocalBackend
        private set
    lateinit var audioEngine: AudioEngine
        private set
    lateinit var booksDir: File
        private set
    lateinit var localCacheDir: File
        private set

    override fun onCreate() {
        super.onCreate()
        secrets = AndroidSecretStore(this)
        booksDir = File(filesDir, "books").apply { mkdirs() }
        localCacheDir = File(cacheDir, "folio_local").apply { mkdirs() }
        val localStore = LocalStore(File(filesDir, "local_store"))
        localBackend = LocalBackend(localStore, booksDir, localCacheDir, secrets)
        audioEngine = AudioEngine(this)
    }
}
