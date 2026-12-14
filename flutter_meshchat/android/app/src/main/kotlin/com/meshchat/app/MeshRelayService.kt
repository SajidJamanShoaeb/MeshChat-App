package com.meshchat.app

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
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

class MeshRelayService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null
    private var lastPeerCount: Int = 0
    private var lastRelayedCount: Int = 0
    private var lastExtenderOn: Boolean = true
    private var lastRescueMode: Boolean = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action == ACTION_STOP) {
            isRunning = false
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        ensureChannel()
        isRunning = true

        if (action == ACTION_WAKEUP_PULSE) {
            val reason = intent?.getStringExtra(EXTRA_WAKEUP_REASON).orEmpty()
            // Short transient 25s wake lock so Wi-Fi Direct / TCP transfer finishes,
            // then returns smoothly to hardware-offloaded deep sleep.
            acquireWakeLock(durationMs = 25_000L)
            val notification = buildNotification(
                peerCount = lastPeerCount,
                relayedCount = lastRelayedCount,
                extenderOn = lastExtenderOn,
                rescueMode = lastRescueMode,
                wakeupStatus = if (reason.isNotEmpty()) "Wakeup Transfer ($reason)" else "Wakeup Transfer"
            )
            startCompatForeground(notification)
            return START_STICKY
        }

        val peerCount = intent?.getIntExtra(EXTRA_PEER_COUNT, lastPeerCount) ?: lastPeerCount
        val relayedCount = intent?.getIntExtra(EXTRA_RELAYED_COUNT, lastRelayedCount) ?: lastRelayedCount
        val extenderOn = intent?.getBooleanExtra(EXTRA_EXTENDER_ON, lastExtenderOn) ?: lastExtenderOn
        val rescueMode = intent?.getBooleanExtra(EXTRA_RESCUE_MODE, lastRescueMode) ?: lastRescueMode

        lastPeerCount = peerCount
        lastRelayedCount = relayedCount
        lastExtenderOn = extenderOn
        lastRescueMode = rescueMode

        if (rescueMode) {
            acquireWakeLock(durationMs = 12 * 60 * 60 * 1000L)
        } else {
            // Normal Everyday Mode: release continuous CPU wake lock so battery drain stays < 2-4%/day.
            releaseWakeLock()
        }

        val notification = buildNotification(
            peerCount = peerCount,
            relayedCount = relayedCount,
            extenderOn = extenderOn,
            rescueMode = rescueMode
        )
        startCompatForeground(notification)
        return START_STICKY
    }

    private fun startCompatForeground(notification: Notification) {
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
    }

    override fun onDestroy() {
        isRunning = false
        releaseWakeLock()
        super.onDestroy()
    }

    private fun acquireWakeLock(durationMs: Long) {
        runCatching {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "MeshChat::RelayWakeLock"
                ).apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
            wakeLock?.acquire(durationMs)
        }
    }

    private fun releaseWakeLock() {
        runCatching {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        }
    }

    private fun ensureChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "MeshChat Offline Mesh Background Service",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps hardware BLE wakeup & emergency SOS listeners alive when the screen is locked."
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(
        peerCount: Int,
        relayedCount: Int,
        extenderOn: Boolean,
        rescueMode: Boolean,
        wakeupStatus: String? = null
    ): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName) ?: Intent()
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, MeshRelayService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val role = when {
            wakeupStatus != null -> wakeupStatus
            rescueMode -> "Disaster Rescue Relay"
            extenderOn -> "BLE Wakeup Standby"
            else -> "Low-Power Direct Standby"
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle("MeshChat Offline Mesh Active")
            .setContentText("$role • $peerCount active peers • $relayedCount packets relayed")
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setOngoing(true)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openIntent)
            .addAction(0, "Stop Service", stopIntent)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "meshchat_bg_channel"
        private const val NOTIFICATION_ID = 4102
        const val ACTION_START_OR_UPDATE = "com.meshchat.app.MESH_START_OR_UPDATE"
        const val ACTION_WAKEUP_PULSE = "com.meshchat.app.MESH_WAKEUP_PULSE"
        const val ACTION_STOP = "com.meshchat.app.MESH_STOP"
        const val EXTRA_PEER_COUNT = "peer_count"
        const val EXTRA_RELAYED_COUNT = "relayed_count"
        const val EXTRA_EXTENDER_ON = "extender_on"
        const val EXTRA_RESCUE_MODE = "rescue_mode"
        const val EXTRA_WAKEUP_REASON = "wakeup_reason"

        @Volatile
        var isRunning: Boolean = false

        fun startOrUpdate(
            context: Context,
            peers: Int,
            relayed: Int,
            extenderOn: Boolean,
            rescueMode: Boolean = false
        ) {
            val intent = Intent(context, MeshRelayService::class.java).apply {
                action = ACTION_START_OR_UPDATE
                putExtra(EXTRA_PEER_COUNT, peers)
                putExtra(EXTRA_RELAYED_COUNT, relayed)
                putExtra(EXTRA_EXTENDER_ON, extenderOn)
                putExtra(EXTRA_RESCUE_MODE, rescueMode)
            }
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun pulseWakeupTransfer(context: Context, reason: String) {
            val intent = Intent(context, MeshRelayService::class.java).apply {
                action = ACTION_WAKEUP_PULSE
                putExtra(EXTRA_WAKEUP_REASON, reason)
            }
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun stop(context: Context) {
            isRunning = false
            val intent = Intent(context, MeshRelayService::class.java).apply {
                action = ACTION_STOP
            }
            runCatching { context.stopService(intent) }
        }
    }
}
