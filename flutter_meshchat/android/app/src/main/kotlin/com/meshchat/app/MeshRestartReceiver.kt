package com.meshchat.app

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock

class MeshRestartReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context?, intent: Intent?) {
        val ctx = context?.applicationContext ?: return
        if (MeshBackgroundService.isManuallyStopped(ctx)) return
        MeshBackgroundService.startFromRestart(ctx)
    }

    companion object {
        private const val ACTION_RESTART_MESH = "com.meshchat.app.ACTION_RESTART_MESH_SERVICE"
        private const val REQ_CODE = 4902

        fun scheduleRestart(context: Context, delayMs: Long = 800L) {
            val ctx = context.applicationContext
            if (MeshBackgroundService.isManuallyStopped(ctx)) return
            val pi = buildPendingIntent(ctx)
            val am = ctx.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val triggerAt = SystemClock.elapsedRealtime() + delayMs.coerceAtLeast(300L)
            runCatching {
                val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
                if (canExact) {
                    am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
                } else {
                    am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
                }
            }.onFailure {
                runCatching {
                    am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
                }
            }
        }

        fun cancelRestart(context: Context) {
            val ctx = context.applicationContext
            val am = ctx.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            runCatching { am.cancel(buildPendingIntent(ctx)) }
        }

        private fun buildPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, MeshRestartReceiver::class.java).apply {
                action = ACTION_RESTART_MESH
            }
            return PendingIntent.getBroadcast(
                context,
                REQ_CODE,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
    }
}
