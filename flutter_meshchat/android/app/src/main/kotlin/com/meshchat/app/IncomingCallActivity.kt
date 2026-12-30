package com.meshchat.app

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.Space
import android.widget.TextView
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import java.lang.ref.WeakReference
import java.util.Locale

/**
 * Isolated lock-screen call UI.
 *
 * Security boundary:
 * - MainActivity NEVER sets showWhenLocked="true", so waking a locked phone for an incoming call
 *   strictly displays this native screen ONLY.
 * - Shows ONLY: Caller's name, Call timer, Mute button, Speaker button, Accept/Decline buttons.
 * - Zero navigation buttons, chats, settings, or access to the main app.
 * - Attempting to navigate away while locked triggers KeyguardManager.requestDismissKeyguard().
 * - Calls finishAndRemoveTask() immediately on decline/end so the phone returns to the lock screen.
 */
class IncomingCallActivity : Activity() {

    private val uiHandler = Handler(Looper.getMainLooper())
    private var senderId: String = ""
    private var callerName: String = "Incoming Call"
    private var callId: String = ""
    private var isVideo: Boolean = false
    private var isActive: Boolean = false
    private var isMuted: Boolean = false
    private var isSpeakerOn: Boolean = false
    private var elapsedSeconds: Int = 0
    private var isClosing: Boolean = false
    private var backInvokedCallback: Any? = null
    private var ringtone: Ringtone? = null

    private lateinit var callerText: TextView
    private lateinit var statusTimerText: TextView
    private lateinit var muteBtn: Button
    private lateinit var speakerBtn: Button
    private lateinit var acceptBtn: Button
    private lateinit var declineEndBtn: Button

    private val autoExpireRunnable = Runnable {
        if (!isActive && !isClosing) {
            stopNativeRingtone()
            MeshBackgroundService.cancelIncomingCallNotification(
                context = applicationContext,
                senderId = senderId,
                callId = callId,
                closeLockScreenUi = false,
            )
            closeAndReturnToLockScreen()
        }
    }

    private val timerTick = object : Runnable {
        override fun run() {
            if (!isActive || isClosing) return
            elapsedSeconds += 1
            statusTimerText.text = formatDuration(elapsedSeconds)
            uiHandler.postDelayed(this, 1000L)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        activeInstanceRef = WeakReference(this)
        configureLockScreenWindow()
        readAndValidateIntent(intent)
        buildMinimalUi()
        registerBackGuard()
        applyUiState()

        if (intent?.getBooleanExtra(EXTRA_AUTO_ANSWER, false) == true && !isActive) {
            handleAcceptClicked()
        } else if (!isActive) {
            startNativeRingtoneAndExpiry()
        }
    }

    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        if (intent == null) return
        setIntent(intent)
        readAndValidateIntent(intent)
        applyUiState()
        if (intent.getBooleanExtra(EXTRA_AUTO_ANSWER, false) && !isActive) {
            handleAcceptClicked()
        } else if (!isActive) {
            startNativeRingtoneAndExpiry()
        }
    }

    override fun onDestroy() {
        uiHandler.removeCallbacks(timerTick)
        uiHandler.removeCallbacks(autoExpireRunnable)
        stopNativeRingtone()
        unregisterBackGuard()
        if (activeInstanceRef?.get() === this) {
            activeInstanceRef = null
        }
        super.onDestroy()
    }

    private fun startNativeRingtoneAndExpiry() {
        uiHandler.removeCallbacks(autoExpireRunnable)
        uiHandler.postDelayed(autoExpireRunnable, 25_000L)
        runCatching {
            if (ringtone?.isPlaying == true) return
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            ringtone = RingtoneManager.getRingtone(applicationContext, uri)?.apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    isLooping = true
                }
                audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                play()
            }
        }
    }

    private fun stopNativeRingtone() {
        uiHandler.removeCallbacks(autoExpireRunnable)
        runCatching { ringtone?.stop() }
        ringtone = null
    }

    @Suppress("DEPRECATION")
    private fun configureLockScreenWindow() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun readAndValidateIntent(src: Intent?) {
        if (src == null) return
        senderId = src.getStringExtra(MeshBackgroundService.EXTRA_LAUNCH_CONVERSATION)
            ?.trim()
            ?.lowercase(Locale.ROOT)
            ?.take(64)
            .orEmpty()
        val rawCaller = src.getStringExtra(EXTRA_CALLER_NAME)
            ?.trim()
            ?.take(64)
            .orEmpty()
        callerName = when {
            rawCaller.isNotEmpty() -> rawCaller
            senderId.isNotEmpty() -> "@$senderId"
            else -> "MeshChat Caller"
        }
        callId = src.getStringExtra(MeshBackgroundService.EXTRA_CALL_ID)
            ?.trim()
            ?.take(128)
            .orEmpty()
        isVideo = src.getBooleanExtra(EXTRA_IS_VIDEO, false)
        if (src.getBooleanExtra(EXTRA_IS_ACTIVE, false)) {
            isActive = true
        }
    }

    private fun dp(value: Int): Int {
        return (value * resources.displayMetrics.density).toInt()
    }

    private fun roundedDrawable(fillColor: Int, radiusDp: Int, strokeColor: Int = Color.TRANSPARENT): GradientDrawable {
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(radiusDp).toFloat()
            setColor(fillColor)
            if (strokeColor != Color.TRANSPARENT) {
                setStroke(dp(1), strokeColor)
            }
        }
    }

    private fun buildMinimalUi() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setBackgroundColor(Color.parseColor("#0B1020"))
            setPadding(dp(28), dp(72), dp(28), dp(52))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.MATCH_PARENT
            )
        }

        val callBadge = TextView(this).apply {
            text = if (isVideo) "INCOMING VIDEO CALL" else "INCOMING VOICE CALL"
            setTextColor(Color.parseColor("#93C5FD"))
            textSize = 12f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            letterSpacing = 0.14f
            gravity = Gravity.CENTER
        }
        root.addView(callBadge)

        root.addView(Space(this), LinearLayout.LayoutParams(1, dp(18)))

        callerText = TextView(this).apply {
            text = callerName
            setTextColor(Color.WHITE)
            textSize = 30f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER
            maxLines = 2
        }
        root.addView(callerText)

        root.addView(Space(this), LinearLayout.LayoutParams(1, dp(14)))

        statusTimerText = TextView(this).apply {
            text = "Ringing..."
            setTextColor(Color.parseColor("#CBD5E1"))
            textSize = 20f
            typeface = Typeface.create(Typeface.MONOSPACE, Typeface.NORMAL)
            gravity = Gravity.CENTER
        }
        root.addView(statusTimerText)

        root.addView(Space(this), LinearLayout.LayoutParams(1, 0, 1f))

        // Secondary controls row: ONLY Mute & Speaker
        val togglesRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        }

        muteBtn = Button(this).apply {
            text = "Mute"
            isAllCaps = false
            setTextColor(Color.WHITE)
            textSize = 15f
            minHeight = dp(56)
            minimumHeight = dp(56)
            layoutParams = LinearLayout.LayoutParams(0, dp(56), 1f).apply {
                marginEnd = dp(10)
            }
            setOnClickListener { handleToggleMute() }
        }

        speakerBtn = Button(this).apply {
            text = "Speaker"
            isAllCaps = false
            setTextColor(Color.WHITE)
            textSize = 15f
            minHeight = dp(56)
            minimumHeight = dp(56)
            layoutParams = LinearLayout.LayoutParams(0, dp(56), 1f).apply {
                marginStart = dp(10)
            }
            setOnClickListener { handleToggleSpeaker() }
        }

        togglesRow.addView(muteBtn)
        togglesRow.addView(speakerBtn)
        root.addView(togglesRow)

        root.addView(Space(this), LinearLayout.LayoutParams(1, dp(28)))

        // Primary actions row: ONLY Accept & Decline/End
        val actionsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        }

        declineEndBtn = Button(this).apply {
            text = "Decline"
            isAllCaps = false
            setTextColor(Color.WHITE)
            textSize = 17f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            background = roundedDrawable(Color.parseColor("#DC2626"), 32)
            layoutParams = LinearLayout.LayoutParams(0, dp(64), 1f).apply {
                marginEnd = dp(10)
            }
            setOnClickListener { handleDeclineOrEndClicked() }
        }

        acceptBtn = Button(this).apply {
            text = "Accept"
            isAllCaps = false
            setTextColor(Color.WHITE)
            textSize = 17f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            background = roundedDrawable(Color.parseColor("#16A34A"), 32)
            layoutParams = LinearLayout.LayoutParams(0, dp(64), 1f).apply {
                marginStart = dp(10)
            }
            setOnClickListener { handleAcceptClicked() }
        }

        actionsRow.addView(declineEndBtn)
        actionsRow.addView(acceptBtn)
        root.addView(actionsRow)

        setContentView(root)
    }

    private fun applyUiState() {
        callerText.text = callerName
        if (isActive) {
            acceptBtn.visibility = View.GONE
            (declineEndBtn.layoutParams as? LinearLayout.LayoutParams)?.let {
                it.marginEnd = 0
                declineEndBtn.layoutParams = it
            }
            declineEndBtn.text = "End Call"
            statusTimerText.text = formatDuration(elapsedSeconds)
            uiHandler.removeCallbacks(timerTick)
            uiHandler.postDelayed(timerTick, 1000L)
        } else {
            acceptBtn.visibility = View.VISIBLE
            (declineEndBtn.layoutParams as? LinearLayout.LayoutParams)?.let {
                it.marginEnd = dp(10)
                declineEndBtn.layoutParams = it
            }
            declineEndBtn.text = "Decline"
            statusTimerText.text = "Ringing..."
            uiHandler.removeCallbacks(timerTick)
        }

        muteBtn.text = if (isMuted) "Muted" else "Mute"
        muteBtn.background = if (isMuted) {
            roundedDrawable(Color.parseColor("#2563EB"), 28)
        } else {
            roundedDrawable(Color.parseColor("#1E293B"), 28, Color.parseColor("#334155"))
        }

        speakerBtn.text = if (isSpeakerOn) "Speaker On" else "Speaker"
        speakerBtn.background = if (isSpeakerOn) {
            roundedDrawable(Color.parseColor("#2563EB"), 28)
        } else {
            roundedDrawable(Color.parseColor("#1E293B"), 28, Color.parseColor("#334155"))
        }
    }

    private fun handleAcceptClicked() {
        if (isClosing) return
        isActive = true
        elapsedSeconds = 0
        stopNativeRingtone()
        MainActivity.stopActiveRinging()
        MeshBackgroundService.stopBackgroundRingtone()
        MeshBackgroundService.cancelIncomingCallNotification(
            context = applicationContext,
            senderId = senderId,
            callId = callId,
            closeLockScreenUi = false,
        )
        MainActivity.notifyCallActionFromLockScreen(
            action = "accept",
            senderId = senderId,
            callId = callId,
        )
        applyUiState()
    }

    private fun handleDeclineOrEndClicked() {
        if (isClosing) return
        isClosing = true
        uiHandler.removeCallbacks(timerTick)
        stopNativeRingtone()
        MainActivity.stopActiveRinging()
        MeshBackgroundService.stopBackgroundRingtone()
        if (!isActive) {
            MeshBackgroundService.handleDeclineFromNotification(
                context = applicationContext,
                senderId = senderId,
                callId = callId,
                isVideo = isVideo,
            )
            MainActivity.notifyCallActionFromLockScreen(
                action = "decline",
                senderId = senderId,
                callId = callId,
            )
        } else {
            MeshBackgroundService.cancelIncomingCallNotification(
                context = applicationContext,
                senderId = senderId,
                callId = callId,
                closeLockScreenUi = false,
            )
            MainActivity.notifyCallActionFromLockScreen(
                action = "end",
                senderId = senderId,
                callId = callId,
            )
        }
        closeAndReturnToLockScreen()
    }

    private fun handleToggleMute() {
        isMuted = !isMuted
        MainActivity.notifyCallActionFromLockScreen(
            action = "toggleMute",
            senderId = senderId,
            callId = callId,
        )
        applyUiState()
    }

    private fun handleToggleSpeaker() {
        isSpeakerOn = !isSpeakerOn
        runCatching {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            @Suppress("DEPRECATION")
            am.isSpeakerphoneOn = isSpeakerOn
        }
        MainActivity.notifyCallActionFromLockScreen(
            action = "toggleSpeaker",
            senderId = senderId,
            callId = callId,
        )
        applyUiState()
    }

    private fun registerBackGuard() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val cb = OnBackInvokedCallback {
                handleAttemptToLeaveCallScreen()
            }
            backInvokedCallback = cb
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                cb
            )
        }
    }

    private fun unregisterBackGuard() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            (backInvokedCallback as? OnBackInvokedCallback)?.let {
                runCatching { onBackInvokedDispatcher.unregisterOnBackInvokedCallback(it) }
            }
            backInvokedCallback = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        handleAttemptToLeaveCallScreen()
    }

    private fun handleAttemptToLeaveCallScreen() {
        val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        if (km?.isKeyguardLocked == true) {
            // Force system PIN/pattern/biometric unlock before leaving while locked.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                km.requestDismissKeyguard(this, null)
            }
            return
        }
        // Even when unlocked, keep user isolated unless call is ended.
        if (!isActive) {
            handleDeclineOrEndClicked()
        }
    }

    private fun closeAndReturnToLockScreen() {
        isClosing = true
        uiHandler.removeCallbacks(timerTick)
        runCatching { finishAndRemoveTask() }
        if (!isFinishing) {
            runCatching { finish() }
        }
    }

    private fun formatDuration(totalSeconds: Int): String {
        val safe = totalSeconds.coerceAtLeast(0)
        val mins = safe / 60
        val secs = safe % 60
        return String.format(Locale.US, "%02d:%02d", mins, secs)
    }

    companion object {
        const val EXTRA_CALLER_NAME = "mesh_caller_name"
        const val EXTRA_IS_VIDEO = "mesh_call_is_video"
        const val EXTRA_IS_ACTIVE = "mesh_call_is_active"
        const val EXTRA_AUTO_ANSWER = "mesh_call_auto_answer"

        @Volatile
        private var activeInstanceRef: WeakReference<IncomingCallActivity>? = null

        fun syncCallState(
            phase: String,
            callerName: String?,
            callId: String?,
            isMuted: Boolean,
            isSpeakerOn: Boolean,
            durationSeconds: Int,
        ) {
            val act = activeInstanceRef?.get() ?: return
            act.uiHandler.post {
                if (phase == "idle") {
                    act.closeAndReturnToLockScreen()
                    return@post
                }
                if (!callerName.isNullOrBlank()) {
                    act.callerName = callerName.trim().take(64)
                }
                if (!callId.isNullOrBlank()) {
                    act.callId = callId.trim().take(128)
                }
                act.isActive = phase == "active"
                act.isMuted = isMuted
                act.isSpeakerOn = isSpeakerOn
                if (act.isActive && durationSeconds >= 0) {
                    act.elapsedSeconds = durationSeconds
                }
                act.applyUiState()
            }
        }

        fun finishIfActive(callId: String? = null) {
            val act = activeInstanceRef?.get() ?: return
            act.uiHandler.post {
                if (callId.isNullOrBlank() || act.callId.isBlank() || act.callId == callId) {
                    act.closeAndReturnToLockScreen()
                }
            }
        }
    }
}
