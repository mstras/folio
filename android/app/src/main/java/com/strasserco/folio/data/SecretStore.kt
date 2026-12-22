package com.strasserco.folio.data

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey

interface SecretStore {
    fun get(key: String): String
    fun set(key: String, value: String)
    fun delete(key: String)

    companion object {
        const val MASK = "••••••"
        fun sourceKey(id: Int): String = "source:$id"
        const val GEMINI_KEY = "ai:gemini"
        const val OPENAI_KEY = "ai:openai"
        const val SERVER_TOKEN = "server:token"
    }
}

class AndroidSecretStore(context: Context) : SecretStore {
    private val prefs: SharedPreferences = runCatching {
        val masterKey = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            "folio_secrets",
            masterKey,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
        )
    }.getOrElse {
        context.getSharedPreferences("folio_secrets_fallback", Context.MODE_PRIVATE)
    }

    override fun get(key: String): String = prefs.getString(key, "") ?: ""

    override fun set(key: String, value: String) {
        if (value.isEmpty()) {
            delete(key)
        } else {
            prefs.edit().putString(key, value).apply()
        }
    }

    override fun delete(key: String) {
        prefs.edit().remove(key).apply()
    }
}

class InMemorySecretStore : SecretStore {
    private val map = mutableMapOf<String, String>()
    @Synchronized override fun get(key: String): String = map[key] ?: ""
    @Synchronized override fun set(key: String, value: String) {
        if (value.isEmpty()) map.remove(key) else map[key] = value
    }
    @Synchronized override fun delete(key: String) { map.remove(key) }
}
