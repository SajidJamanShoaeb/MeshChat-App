package com.example.network

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.BatteryManager
import android.os.PowerManager
import android.provider.Settings
import com.example.data.preferences.BatteryPowerProfile
import com.example.data.preferences.UserMeshSettings
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class BatteryTelemetryState(
    val batteryPercent: Int = 100,
    val isCharging: Boolean = false,
    val isOsPowerSaveMode: Boolean = false,
    val isScreenInteractive: Boolean = true,
    val isRelayAllowedByBattery: Boolean = true,
    val isIgnoringBatteryOptimizations: Boolean = false,
    val throttleReason: String? = null
)

class BatteryOptimizationManager(context: Context) {

    private val appContext = context.applicationContext
    private val powerManager = appContext.getSystemService(Context.POWER_SERVICE) as PowerManager

    private val _telemetry = MutableStateFlow(readCurrentSnapshot())
    val telemetry: StateFlow<BatteryTelemetryState> = _telemetry.asStateFlow()

    private var registered = false

    private val systemReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            refreshState()
        }
    }

    fun startMonitoring() {
        if (registered) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_BATTERY_CHANGED)
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
        }
        appContext.registerReceiver(systemReceiver, filter)
        registered = true
        refreshState()
    }

    fun stopMonitoring() {
        if (!registered) return
        runCatching { appContext.unregisterReceiver(systemReceiver) }
        registered = false
    }

    fun refreshState(settings: UserMeshSettings? = null): BatteryTelemetryState {
        val snapshot = readCurrentSnapshot(settings)
        _telemetry.value = snapshot
        return snapshot
    }

    fun computeEffectiveSchedule(settings: UserMeshSettings): Pair<Long, Long> {
        val state = refreshState(settings)
        return when {
            !state.isRelayAllowedByBattery -> 8_000L to 60_000L
            !state.isScreenInteractive && settings.powerProfile != BatteryPowerProfile.HIGH_PERFORMANCE ->
                10_000L to 45_000L
            state.isOsPowerSaveMode -> 10_000L to 35_000L
            else -> settings.powerProfile.activeScanWindowMs to settings.powerProfile.idleSleepWindowMs
        }
    }

    private fun readCurrentSnapshot(settings: UserMeshSettings? = null): BatteryTelemetryState {
        val batteryIntent = appContext.registerReceiver(
            null,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        )
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val percent = if (level >= 0 && scale > 0) (level * 100) / scale else 100

        val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL

        val osSaver = powerManager.isPowerSaveMode
        val interactive = powerManager.isInteractive
        val ignoringOpt = powerManager.isIgnoringBatteryOptimizations(appContext.packageName)

        val threshold = settings?.autoPauseBelowBatteryPercent ?: 20
        val belowThreshold = percent < threshold && !isCharging
        val ultraSaverLocked = settings?.powerProfile == BatteryPowerProfile.ULTRA_SAVER &&
            !interactive && !isCharging

        val reason = when {
            belowThreshold -> "Battery below $threshold% ($percent%). Repeater paused to save power."
            ultraSaverLocked -> "Ultra Battery Saver: repeater paused while screen is locked."
            osSaver -> "Android Power Saver active: extended Wi-Fi scan sleep intervals."
            else -> null
        }

        return BatteryTelemetryState(
            batteryPercent = percent,
            isCharging = isCharging,
            isOsPowerSaveMode = osSaver,
            isScreenInteractive = interactive,
            isRelayAllowedByBattery = !belowThreshold && !ultraSaverLocked,
            isIgnoringBatteryOptimizations = ignoringOpt,
            throttleReason = reason
        )
    }

    @SuppressLint("BatteryLife")
    fun createRequestIgnoreBatteryOptimizationIntent(): Intent {
        return Intent(
            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
            Uri.parse("package:${appContext.packageName}")
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    fun createBatteryOptimizationSettingsFallbackIntent(): Intent {
        return Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }
}
