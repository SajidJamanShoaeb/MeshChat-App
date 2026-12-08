package com.example.network

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.example.MainActivity
import com.example.R
import com.example.permissions.PermissionHelper

class MeshRelayService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        if (!PermissionHelper.hasWifiMeshPermissions(this)) {
            stopSelf()
            return START_NOT_STICKY
        }

        ensureChannel()
        val peerCount = intent?.getIntExtra(EXTRA_PEER_COUNT, 0) ?: 0
        val relayedCount = intent?.getIntExtra(EXTRA_RELAYED_COUNT, 0) ?: 0
        val extenderOn = intent?.getBooleanExtra(EXTRA_EXTENDER_ON, true) ?: true
        val notification = buildNotification(peerCount, relayedCount, extenderOn)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_STICKY
    }

    private fun ensureChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Wi-Fi Mesh Background Service",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps Wi-Fi Direct sockets, calls, and Meshtastic-style relay active."
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(peerCount: Int, relayedCount: Int, extenderOn: Boolean): Notification {
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, MeshRelayService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val role = if (extenderOn) "Mesh Extender ON" else "Direct Mode Only"
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher_round)
            .setContentTitle("MeshChat Online ($role)")
            .setContentText("$peerCount Wi-Fi peers • $relayedCount packets relayed")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openIntent)
            .addAction(0, "Stop Service", stopIntent)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "mesh_relay_channel"
        private const val NOTIFICATION_ID = 4102
        const val ACTION_START_OR_UPDATE = "com.example.action.MESH_START_OR_UPDATE"
        const val ACTION_STOP = "com.example.action.MESH_STOP"
        const val EXTRA_PEER_COUNT = "extra_peer_count"
        const val EXTRA_RELAYED_COUNT = "extra_relayed_count"
        const val EXTRA_EXTENDER_ON = "extra_extender_on"

        fun startOrUpdate(
            context: Context,
            peerCount: Int,
            relayedCount: Int,
            extenderOn: Boolean
        ) {
            if (!PermissionHelper.hasWifiMeshPermissions(context)) return
            val intent = Intent(context, MeshRelayService::class.java).apply {
                action = ACTION_START_OR_UPDATE
                putExtra(EXTRA_PEER_COUNT, peerCount)
                putExtra(EXTRA_RELAYED_COUNT, relayedCount)
                putExtra(EXTRA_EXTENDER_ON, extenderOn)
            }
            runCatching {
                ContextCompat.startForegroundService(context, intent)
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, MeshRelayService::class.java).apply {
                action = ACTION_STOP
            }
            runCatching { context.stopService(intent) }
        }
    }
}
