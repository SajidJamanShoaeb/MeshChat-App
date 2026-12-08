package com.example.permissions

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat

data class PermissionRequirementItem(
    val permission: String,
    val title: String,
    val reason: String,
    val isGranted: Boolean
)

object PermissionHelper {

    /**
     * Strictly Wi-Fi-only runtime permissions per Android OS version (API 26 to API 35):
     * - Android 8.0 - 12 (API 26 - 32): ACCESS_FINE_LOCATION + ACCESS_COARSE_LOCATION (needed for WifiP2pManager)
     * - Android 13 - 15 (API 33 - 35): NEARBY_WIFI_DEVICES (neverForLocation, no Location prompt needed)
     */
    fun getRequiredWifiMeshPermissions(): List<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            listOf(Manifest.permission.NEARBY_WIFI_DEVICES)
        } else {
            listOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION
            )
        }
    }

    fun getStartupPermissionsToRequest(): List<String> {
        val permissions = getRequiredWifiMeshPermissions().toMutableList()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            permissions += Manifest.permission.POST_NOTIFICATIONS
        }
        return permissions.distinct()
    }

    fun hasWifiMeshPermissions(context: Context): Boolean {
        return getRequiredWifiMeshPermissions().all { permission ->
            ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
        }
    }

    fun hasRecordAudioPermission(context: Context): Boolean {
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun hasNotificationPermission(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    fun inspectPermissions(context: Context): List<PermissionRequirementItem> {
        val allToInspect = (getStartupPermissionsToRequest() + Manifest.permission.RECORD_AUDIO).distinct()
        return allToInspect.map { perm ->
            val granted = ContextCompat.checkSelfPermission(context, perm) ==
                PackageManager.PERMISSION_GRANTED
            val (title, reason) = when (perm) {
                Manifest.permission.NEARBY_WIFI_DEVICES ->
                    "Nearby Wi-Fi Devices (Android 13–15)" to
                        "Discovers nearby phones via Wi-Fi Direct & DNS-SD without location access."
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION ->
                    "Location for Wi-Fi P2P (Android 8–12)" to
                        "Required by Android 8–12 to scan Wi-Fi Direct & DNS-SD peers."
                Manifest.permission.POST_NOTIFICATIONS ->
                    "Foreground Mesh Notification (Android 13+)" to
                        "Displays active Wi-Fi relay status when running in background."
                Manifest.permission.RECORD_AUDIO ->
                    "Microphone (Offline Voice Calls)" to
                        "Streams real-time voice audio over local Wi-Fi UDP sockets."
                else -> perm.substringAfterLast('.') to "Required for offline Wi-Fi messaging."
            }
            PermissionRequirementItem(
                permission = perm,
                title = title,
                reason = reason,
                isGranted = granted
            )
        }
    }
}
