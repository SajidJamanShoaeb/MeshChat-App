package com.example.security

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import java.util.UUID

class SecurePrefsManager(context: Context) {

    private val prefs: SharedPreferences = createEncryptedPrefs(context.applicationContext)

    fun saveSession(
        username: String,
        publicKeyBase64: String,
        privateKeyBase64: String
    ) {
        prefs.edit()
            .putString(KEY_ACTIVE_USERNAME, username)
            .putString(KEY_SESSION_TOKEN, UUID.randomUUID().toString())
            .putString(privateKeySlot(username), privateKeyBase64)
            .putString(publicKeySlot(username), publicKeyBase64)
            .apply()
    }

    fun getActiveUsername(): String? = prefs.getString(KEY_ACTIVE_USERNAME, null)

    fun getSessionToken(): String? = prefs.getString(KEY_SESSION_TOKEN, null)

    fun getPrivateKey(username: String): String? = prefs.getString(privateKeySlot(username), null)

    fun getPublicKey(username: String): String? = prefs.getString(publicKeySlot(username), null)

    fun clearSession() {
        prefs.edit()
            .remove(KEY_ACTIVE_USERNAME)
            .remove(KEY_SESSION_TOKEN)
            .apply()
    }

    private fun privateKeySlot(username: String) = "ec_priv_${username.lowercase()}"
    private fun publicKeySlot(username: String) = "ec_pub_${username.lowercase()}"

    private fun createEncryptedPrefs(appContext: Context): SharedPreferences {
        return try {
            val masterKey = MasterKey.Builder(appContext)
                .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                .build()
            EncryptedSharedPreferences.create(
                appContext,
                PREFS_NAME,
                masterKey,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
            )
        } catch (t: Throwable) {
            // Fallback only if Android Keystore is unavailable (e.g., JVM/Robolectric environment)
            Log.w("SecurePrefsManager", "Falling back to standard prefs in non-Keystore env", t)
            appContext.getSharedPreferences("${PREFS_NAME}_fallback", Context.MODE_PRIVATE)
        }
    }

    companion object {
        private const val PREFS_NAME = "meshchat_secure_vault"
        private const val KEY_ACTIVE_USERNAME = "active_username"
        private const val KEY_SESSION_TOKEN = "session_token"
    }
}
