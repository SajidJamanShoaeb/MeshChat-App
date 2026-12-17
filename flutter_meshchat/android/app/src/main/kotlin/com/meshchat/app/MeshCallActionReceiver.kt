package com.meshchat.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Handles background notification actions (e.g. "Decline" on CallStyle incoming call notifications)
 * immediately without needing to launch an Activity.
 */
class MeshCallActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        val ctx = context ?: return
        val action = intent?.action ?: return
        if (action == ACTION_DECLINE_CALL) {
            val senderId = intent.getStringExtra(MeshBackgroundService.EXTRA_LAUNCH_CONVERSATION)
                ?.trim()
                ?.lowercase()
                .orEmpty()
            val callId = intent.getStringExtra(MeshBackgroundService.EXTRA_CALL_ID)
                ?.trim()
                .orEmpty()
            val isVideo = intent.getBooleanExtra(EXTRA_IS_VIDEO, false)
            MeshBackgroundService.handleDeclineFromNotification(
                context = ctx.applicationContext,
                senderId = senderId,
                callId = callId,
                isVideo = isVideo,
            )
            MainActivity.notifyCallDeclinedFromNotification(senderId = senderId, callId = callId)
        }
    }

    companion object {
        const val ACTION_DECLINE_CALL = "com.meshchat.app.ACTION_DECLINE_CALL"
        const val EXTRA_IS_VIDEO = "mesh_is_video"
    }
}
