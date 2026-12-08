package com.example

import android.app.Application
import com.example.data.local.MeshChatDatabase
import com.example.data.preferences.AppPreferencesRepository
import com.example.data.repository.AuthRepository
import com.example.data.repository.ChatRepository
import com.example.network.BatteryOptimizationManager
import com.example.network.WifiDirectMeshManager
import com.example.network.WifiVoiceCallEngine
import com.example.security.SecurePrefsManager

class MeshChatApplication : Application() {

    val database: MeshChatDatabase by lazy { MeshChatDatabase.getInstance(this) }
    val securePrefsManager: SecurePrefsManager by lazy { SecurePrefsManager(this) }
    val preferencesRepository: AppPreferencesRepository by lazy { AppPreferencesRepository(this) }

    val authRepository: AuthRepository by lazy {
        AuthRepository(database.accountDao(), securePrefsManager)
    }

    val chatRepository: ChatRepository by lazy {
        ChatRepository(database.peerDao(), database.messageDao())
    }

    val batteryOptimizationManager: BatteryOptimizationManager by lazy {
        BatteryOptimizationManager(this)
    }

    val wifiVoiceCallEngine: WifiVoiceCallEngine by lazy {
        WifiVoiceCallEngine(this)
    }

    val wifiDirectMeshManager: WifiDirectMeshManager by lazy {
        WifiDirectMeshManager(
            context = this,
            authRepository = authRepository,
            chatRepository = chatRepository,
            preferencesRepository = preferencesRepository,
            batteryOptimizationManager = batteryOptimizationManager,
            voiceCallEngine = wifiVoiceCallEngine
        )
    }

    override fun onCreate() {
        super.onCreate()
        wifiDirectMeshManager.startCoordinator()
    }
}
