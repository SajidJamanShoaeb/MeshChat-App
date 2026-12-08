package com.example.data.preferences

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import com.example.ui.theme.AppThemeMode
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

private val Context.meshPreferencesDataStore: DataStore<Preferences> by preferencesDataStore(
    name = "meshchat_preferences"
)

enum class BatteryPowerProfile(
    val title: String,
    val description: String,
    val activeScanWindowMs: Long,
    val idleSleepWindowMs: Long
) {
    BALANCED(
        title = "Balanced Duty-Cycle",
        description = "Cycles Wi-Fi Direct DNS-SD discovery 15s ON / 15s OFF when idle.",
        activeScanWindowMs = 15_000L,
        idleSleepWindowMs = 15_000L
    ),
    HIGH_PERFORMANCE(
        title = "Continuous Mesh Extender",
        description = "Always-on Wi-Fi Direct scanning & instant packet forwarding.",
        activeScanWindowMs = 60_000L,
        idleSleepWindowMs = 0L
    ),
    ULTRA_SAVER(
        title = "Ultra Battery Saver",
        description = "Scans 10s every 45s. Pauses relay when screen locks.",
        activeScanWindowMs = 10_000L,
        idleSleepWindowMs = 45_000L
    )
}

data class UserMeshSettings(
    val themeMode: AppThemeMode = AppThemeMode.SYSTEM,
    val meshExtenderEnabled: Boolean = true,
    val hopLimit: Int = 5,
    val backgroundRunningEnabled: Boolean = true,
    val powerProfile: BatteryPowerProfile = BatteryPowerProfile.BALANCED,
    val autoPauseBelowBatteryPercent: Int = 20
)

class AppPreferencesRepository(private val context: Context) {

    val settingsFlow: Flow<UserMeshSettings> = context.meshPreferencesDataStore.data.map { prefs ->
        val theme = prefs[KEY_THEME_MODE]
            ?.let { runCatching { AppThemeMode.valueOf(it) }.getOrNull() }
            ?: AppThemeMode.SYSTEM
        val profile = prefs[KEY_POWER_PROFILE]
            ?.let { runCatching { BatteryPowerProfile.valueOf(it) }.getOrNull() }
            ?: BatteryPowerProfile.BALANCED

        UserMeshSettings(
            themeMode = theme,
            meshExtenderEnabled = prefs[KEY_MESH_EXTENDER_ENABLED] ?: true,
            hopLimit = (prefs[KEY_HOP_LIMIT] ?: 5).coerceIn(1, 7),
            backgroundRunningEnabled = prefs[KEY_BACKGROUND_RUNNING_ENABLED] ?: true,
            powerProfile = profile,
            autoPauseBelowBatteryPercent = prefs[KEY_AUTO_PAUSE_BATTERY] ?: 20
        )
    }

    suspend fun setThemeMode(mode: AppThemeMode) {
        context.meshPreferencesDataStore.edit { it[KEY_THEME_MODE] = mode.name }
    }

    suspend fun setMeshExtenderEnabled(enabled: Boolean) {
        context.meshPreferencesDataStore.edit { it[KEY_MESH_EXTENDER_ENABLED] = enabled }
    }

    suspend fun setHopLimit(hops: Int) {
        context.meshPreferencesDataStore.edit { it[KEY_HOP_LIMIT] = hops.coerceIn(1, 7) }
    }

    suspend fun setBackgroundRunningEnabled(enabled: Boolean) {
        context.meshPreferencesDataStore.edit { it[KEY_BACKGROUND_RUNNING_ENABLED] = enabled }
    }

    suspend fun setPowerProfile(profile: BatteryPowerProfile) {
        context.meshPreferencesDataStore.edit { it[KEY_POWER_PROFILE] = profile.name }
    }

    suspend fun setAutoPauseBatteryPercent(percent: Int) {
        context.meshPreferencesDataStore.edit { it[KEY_AUTO_PAUSE_BATTERY] = percent.coerceIn(5, 50) }
    }

    companion object {
        private val KEY_THEME_MODE = stringPreferencesKey("theme_mode")
        private val KEY_MESH_EXTENDER_ENABLED = booleanPreferencesKey("mesh_extender_enabled")
        private val KEY_HOP_LIMIT = intPreferencesKey("hop_limit")
        private val KEY_BACKGROUND_RUNNING_ENABLED = booleanPreferencesKey("background_running_enabled")
        private val KEY_POWER_PROFILE = stringPreferencesKey("power_profile")
        private val KEY_AUTO_PAUSE_BATTERY = intPreferencesKey("auto_pause_battery_percent")
    }
}
