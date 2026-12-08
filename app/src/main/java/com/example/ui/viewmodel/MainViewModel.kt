package com.example.ui.viewmodel

import android.content.Intent
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.example.MeshChatApplication
import com.example.data.local.LocalAccountEntity
import com.example.data.local.MessageEntity
import com.example.data.local.PeerEntity
import com.example.data.preferences.AppPreferencesRepository
import com.example.data.preferences.BatteryPowerProfile
import com.example.data.preferences.UserMeshSettings
import com.example.data.repository.AuthRepository
import com.example.data.repository.AuthResult
import com.example.data.repository.ChatRepository
import com.example.network.BatteryOptimizationManager
import com.example.network.BatteryTelemetryState
import com.example.network.MeshNetworkUiState
import com.example.network.VoiceCallUiState
import com.example.network.WifiDirectMeshManager
import com.example.network.WifiVoiceCallEngine
import com.example.ui.theme.AppThemeMode
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

data class AuthUiState(
    val isLoading: Boolean = false,
    val errorMessage: String? = null,
    val hasExistingAccount: Boolean = false
)

class MainViewModel(
    private val authRepository: AuthRepository,
    private val chatRepository: ChatRepository,
    private val preferencesRepository: AppPreferencesRepository,
    private val wifiDirectMeshManager: WifiDirectMeshManager,
    private val voiceCallEngine: WifiVoiceCallEngine,
    private val batteryOptimizationManager: BatteryOptimizationManager
) : ViewModel() {

    private val _authUiState = MutableStateFlow(AuthUiState())
    val authUiState: StateFlow<AuthUiState> = _authUiState.asStateFlow()

    val activeAccount: StateFlow<LocalAccountEntity?> = authRepository.activeAccount
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    val activeUsername: StateFlow<String?> = authRepository.activeUsername

    val settings: StateFlow<UserMeshSettings> = preferencesRepository.settingsFlow
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), UserMeshSettings())

    val meshNetworkState: StateFlow<MeshNetworkUiState> = wifiDirectMeshManager.networkState

    val batteryTelemetry: StateFlow<BatteryTelemetryState> = batteryOptimizationManager.telemetry

    val voiceCallState: StateFlow<VoiceCallUiState> = voiceCallEngine.callState

    @OptIn(ExperimentalCoroutinesApi::class)
    val peers: StateFlow<List<PeerEntity>> = authRepository.activeUsername
        .flatMapLatest { username ->
            if (username.isNullOrBlank()) flowOf(emptyList()) else chatRepository.observePeers(username)
        }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    init {
        viewModelScope.launch {
            val hasAccount = authRepository.hasAnyLocalAccount()
            _authUiState.value = _authUiState.value.copy(hasExistingAccount = hasAccount)
        }
    }

    fun clearAuthError() {
        _authUiState.value = _authUiState.value.copy(errorMessage = null)
    }

    fun register(displayName: String, username: String, password: String) {
        viewModelScope.launch {
            _authUiState.value = _authUiState.value.copy(isLoading = true, errorMessage = null)
            when (val result = authRepository.register(displayName, username, password)) {
                is AuthResult.Success -> {
                    _authUiState.value = AuthUiState(isLoading = false, hasExistingAccount = true)
                }
                is AuthResult.Error -> {
                    _authUiState.value = _authUiState.value.copy(
                        isLoading = false,
                        errorMessage = result.message
                    )
                }
            }
        }
    }

    fun login(username: String, password: String) {
        viewModelScope.launch {
            _authUiState.value = _authUiState.value.copy(isLoading = true, errorMessage = null)
            when (val result = authRepository.login(username, password)) {
                is AuthResult.Success -> {
                    _authUiState.value = AuthUiState(isLoading = false, hasExistingAccount = true)
                }
                is AuthResult.Error -> {
                    _authUiState.value = _authUiState.value.copy(
                        isLoading = false,
                        errorMessage = result.message
                    )
                }
            }
        }
    }

    fun logout() {
        voiceCallEngine.endCall()
        wifiDirectMeshManager.stopMesh()
        authRepository.logout()
    }

    fun updateDisplayName(newName: String, onResult: (Boolean, String) -> Unit) {
        viewModelScope.launch {
            val res = authRepository.updateDisplayName(newName)
            res.onSuccess {
                onResult(true, "Display name updated to $it")
            }.onFailure { err ->
                onResult(false, err.message ?: "Could not update display name")
            }
        }
    }

    fun observePeer(peerUsername: String): Flow<PeerEntity?> =
        chatRepository.observePeer(peerUsername)

    fun observeConversation(peerUsername: String): Flow<List<MessageEntity>> {
        val owner = activeUsername.value ?: return flowOf(emptyList())
        return chatRepository.observeMessages(owner, peerUsername)
    }

    fun openChat(peerUsername: String) {
        wifiDirectMeshManager.setActiveChatPeer(peerUsername)
        viewModelScope.launch {
            chatRepository.clearUnread(peerUsername)
        }
    }

    fun closeChat() {
        wifiDirectMeshManager.setActiveChatPeer(null)
    }

    fun toggleFriend(peerUsername: String, isFriend: Boolean) {
        viewModelScope.launch {
            chatRepository.setFriend(peerUsername, isFriend)
        }
    }

    fun connectWifiDirectPeer(deviceAddress: String) {
        wifiDirectMeshManager.connectToDiscoveredWifiPeer(deviceAddress)
    }

    fun sendTextMessage(peerUsername: String, content: String) {
        val clean = content.trim()
        if (clean.isEmpty()) return
        viewModelScope.launch {
            wifiDirectMeshManager.sendTextMessage(peerUsername, clean)
        }
    }

    fun sendImageMessage(peerUsername: String, uri: Uri) {
        viewModelScope.launch {
            wifiDirectMeshManager.sendImageMessage(peerUsername, uri)
        }
    }

    fun startVoiceCall(peerUsername: String, displayName: String) {
        wifiDirectMeshManager.initiateVoiceCall(peerUsername, displayName)
    }

    fun acceptVoiceCall() = wifiDirectMeshManager.acceptIncomingVoiceCall()

    fun declineVoiceCall() = wifiDirectMeshManager.declineIncomingVoiceCall()

    fun endVoiceCall() = wifiDirectMeshManager.endActiveVoiceCall()

    fun toggleCallMute() = voiceCallEngine.toggleMute()

    fun toggleCallSpeaker() = voiceCallEngine.toggleSpeaker()

    fun setThemeMode(mode: AppThemeMode) {
        viewModelScope.launch { preferencesRepository.setThemeMode(mode) }
    }

    fun setMeshExtenderEnabled(enabled: Boolean) {
        viewModelScope.launch { preferencesRepository.setMeshExtenderEnabled(enabled) }
    }

    fun setHopLimit(hops: Int) {
        viewModelScope.launch { preferencesRepository.setHopLimit(hops) }
    }

    fun setBackgroundRunningEnabled(enabled: Boolean) {
        viewModelScope.launch { preferencesRepository.setBackgroundRunningEnabled(enabled) }
    }

    fun setPowerProfile(profile: BatteryPowerProfile) {
        viewModelScope.launch { preferencesRepository.setPowerProfile(profile) }
    }

    fun setAutoPauseBatteryPercent(percent: Int) {
        viewModelScope.launch { preferencesRepository.setAutoPauseBatteryPercent(percent) }
    }

    fun onPermissionsUpdated() = wifiDirectMeshManager.onPermissionsUpdated()

    fun triggerScanBurst() = wifiDirectMeshManager.forceManualScanBurst()

    fun onAppForegrounded() = wifiDirectMeshManager.onAppForegrounded()

    fun onAppBackgrounded() = wifiDirectMeshManager.onAppBackgrounded()

    fun getRequestIgnoreBatteryOptimizationIntent(): Intent =
        batteryOptimizationManager.createRequestIgnoreBatteryOptimizationIntent()

    fun getBatterySettingsFallbackIntent(): Intent =
        batteryOptimizationManager.createBatteryOptimizationSettingsFallbackIntent()

    class Factory(private val app: MeshChatApplication) : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>): T {
            return MainViewModel(
                authRepository = app.authRepository,
                chatRepository = app.chatRepository,
                preferencesRepository = app.preferencesRepository,
                wifiDirectMeshManager = app.wifiDirectMeshManager,
                voiceCallEngine = app.wifiVoiceCallEngine,
                batteryOptimizationManager = app.batteryOptimizationManager
            ) as T
        }
    }
}
