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

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            isRunning = false
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        ensureChannel()
        acquireWakeLock()
        isRunning = true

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

    override fun onDestroy() {
        isRunning = false
        releaseWakeLock()
        super.onDestroy()
    }

    private fun acquireWakeLock() {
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
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(12 * 60 * 60 * 1000L)
            }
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
            description = "Keeps offline Wi-Fi Direct, BLE discovery, and incoming call/SOS listeners alive when the screen is locked."
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(peerCount: Int, relayedCount: Int, extenderOn: Boolean): Notification {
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
        val role = if (extenderOn) "Mesh Extender ON" else "Direct Mode"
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
        const val ACTION_STOP = "com.meshchat.app.MESH_STOP"
        const val EXTRA_PEER_COUNT = "peer_count"
        const val EXTRA_RELAYED_COUNT = "relayed_count"
        const val EXTRA_EXTENDER_ON = "extender_on"

        @Volatile
        var isRunning: Boolean = false

        fun startOrUpdate(context: Context, peers: Int, relayed: Int, extenderOn: Boolean) {
            val intent = Intent(context, MeshRelayService::class.java).apply {
                action = ACTION_START_OR_UPDATE
                putExtra(EXTRA_PEER_COUNT, peers)
                putExtra(EXTRA_RELAYED_COUNT, relayed)
                putExtra(EXTRA_EXTENDER_ON, extenderOn)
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
