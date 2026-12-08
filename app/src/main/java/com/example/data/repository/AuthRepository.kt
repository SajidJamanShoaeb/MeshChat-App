package com.example.data.repository

import com.example.data.local.AccountDao
import com.example.data.local.LocalAccountEntity
import com.example.security.CryptoManager
import com.example.security.SecurePrefsManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.withContext

sealed interface AuthResult {
    data class Success(val account: LocalAccountEntity) : AuthResult
    data class Error(val message: String) : AuthResult
}

class AuthRepository(
    private val accountDao: AccountDao,
    private val securePrefsManager: SecurePrefsManager
) {
    private val _activeUsername = MutableStateFlow(restoreValidSessionUsername())
    val activeUsername: StateFlow<String?> = _activeUsername.asStateFlow()

    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    val activeAccount: Flow<LocalAccountEntity?> = _activeUsername.flatMapLatest { username ->
        if (username.isNullOrBlank()) flowOf(null) else accountDao.observeAccount(username)
    }

    private fun restoreValidSessionUsername(): String? {
        val username = securePrefsManager.getActiveUsername()
        val token = securePrefsManager.getSessionToken()
        return if (!username.isNullOrBlank() && !token.isNullOrBlank()) username else null
    }

    suspend fun getActiveAccountSnapshot(): LocalAccountEntity? = withContext(Dispatchers.IO) {
        val username = _activeUsername.value ?: return@withContext null
        accountDao.getAccount(username)
    }

    fun getActivePrivateKey(): String? {
        val username = _activeUsername.value ?: return null
        return securePrefsManager.getPrivateKey(username)
    }

    suspend fun hasAnyLocalAccount(): Boolean = withContext(Dispatchers.IO) {
        accountDao.getAccountCount() > 0
    }

    suspend fun register(
        displayName: String,
        rawUsername: String,
        password: String
    ): AuthResult = withContext(Dispatchers.IO) {
        val cleanName = displayName.trim()
        val cleanUsername = rawUsername.trim().lowercase().replace(Regex("[^a-z0-9_.-]"), "")

        if (cleanName.length < 2) {
            return@withContext AuthResult.Error("Display name must be at least 2 characters.")
        }
        if (cleanUsername.length < 3) {
            return@withContext AuthResult.Error("Username must be at least 3 letters or numbers.")
        }
        if (password.length < 6) {
            return@withContext AuthResult.Error("Password must be at least 6 characters.")
        }
        if (accountDao.getAccount(cleanUsername) != null) {
            return@withContext AuthResult.Error("Username @$cleanUsername already exists on this device.")
        }

        val salt = CryptoManager.generateSaltBase64()
        val hash = CryptoManager.hashPassword(password.toCharArray(), salt)
        val ecKeyPair = CryptoManager.generateEcKeyPair()

        val account = LocalAccountEntity(
            username = cleanUsername,
            displayName = cleanName,
            passwordHash = hash,
            passwordSalt = salt,
            publicKeyBase64 = ecKeyPair.publicKeyBase64
        )
        accountDao.insertAccount(account)
        securePrefsManager.saveSession(
            username = cleanUsername,
            publicKeyBase64 = ecKeyPair.publicKeyBase64,
            privateKeyBase64 = ecKeyPair.privateKeyBase64
        )
        _activeUsername.value = cleanUsername
        AuthResult.Success(account)
    }

    suspend fun login(rawUsername: String, password: String): AuthResult = withContext(Dispatchers.IO) {
        val cleanUsername = rawUsername.trim().lowercase()
        if (cleanUsername.isBlank() || password.isBlank()) {
            return@withContext AuthResult.Error("Enter both username and password.")
        }
        val account = accountDao.getAccount(cleanUsername)
            ?: return@withContext AuthResult.Error("No local account found for @$cleanUsername.")

        val valid = CryptoManager.verifyPassword(
            password = password.toCharArray(),
            saltBase64 = account.passwordSalt,
            expectedHashBase64 = account.passwordHash
        )
        if (!valid) {
            return@withContext AuthResult.Error("Incorrect password for @$cleanUsername.")
        }

        val privateKey = securePrefsManager.getPrivateKey(cleanUsername)
            ?: CryptoManager.generateEcKeyPair().privateKeyBase64
        securePrefsManager.saveSession(
            username = cleanUsername,
            publicKeyBase64 = account.publicKeyBase64,
            privateKeyBase64 = privateKey
        )
        _activeUsername.value = cleanUsername
        AuthResult.Success(account)
    }

    suspend fun updateDisplayName(newDisplayName: String): Result<String> = withContext(Dispatchers.IO) {
        val clean = newDisplayName.trim()
        val username = _activeUsername.value ?: return@withContext Result.failure(IllegalStateException("Not logged in"))
        if (clean.length < 2) {
            return@withContext Result.failure(IllegalArgumentException("Display name must be at least 2 characters"))
        }
        accountDao.updateDisplayName(username, clean)
        Result.success(clean)
    }

    fun logout() {
        securePrefsManager.clearSession()
        _activeUsername.value = null
    }
}
