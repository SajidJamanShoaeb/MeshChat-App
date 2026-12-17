package com.meshchat.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class MeshBootReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context?, intent: Intent?) {
        val ctx = context?.applicationContext ?: return
        val action = intent?.action ?: return
        if (action != Intent.ACTION_BOOT_COMPLETED &&
            action != Intent.ACTION_LOCKED_BOOT_COMPLETED &&
            action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }

        // During Direct Boot (LOCKED_BOOT_COMPLETED), credential-encrypted prefs may
        // be unavailable until user unlock; defer cleanly to BOOT_COMPLETED.
        val manuallyStopped = runCatching {
            MeshBackgroundService.isManuallyStopped(ctx)
        }.getOrElse { return }

        if (manuallyStopped) return
        if (!MeshBackgroundService.hasAnyMeshPermission(ctx)) return

        MeshBackgroundService.startFromBoot(ctx)
    }
}
