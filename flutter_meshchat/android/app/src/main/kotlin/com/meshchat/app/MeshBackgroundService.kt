package com.meshchat.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.KeyguardManager
import android.app.Service
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Base64
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.io.DataInputStream
import java.io.EOFException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.MulticastSocket
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.Collections
import java.util.LinkedHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class MeshBackgroundService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var lastPeerCount: Int = 0
    private var lastRelayedCount: Int = 0
    private var lastExtenderOn: Boolean = true
    private var lastRescueMode: Boolean = false

    private val bgListenersRunning = AtomicBoolean(false)
    @Volatile
    private var udpSocket: MulticastSocket? = null
    @Volatile
    private var tcpServer: ServerSocket? = null
    private var udpThread: Thread? = null
    private var tcpThread: Thread? = null
    private var tcpClientPool: ExecutorService? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val callAutoCancelRunnable = Runnable {
        cancelIncomingCallNotification(applicationContext, activeCallPeerId, activeCallId)
    }

    private val seenPacketIds = Collections.synchronizedMap(
        object : LinkedHashMap<String, Long>(256, 0.75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Long>?): Boolean {
                return size > 400
            }
        }
    )

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        activeInstance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        activeInstance = this
        val action = intent?.action
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        if (action == ACTION_STOP) {
            prefs.edit().putBoolean(PREF_MANUAL_STOP, true).apply()
            isRunning = false
            isFlutterUiActive = false
            MeshRestartReceiver.cancelRestart(applicationContext)
            mainHandler.removeCallbacks(callAutoCancelRunnable)
            cancelIncomingCallNotification(applicationContext, activeCallPeerId, activeCallId)
            stopBackgroundSockets()
            unregisterBleHardwareWakeup()
            releaseWifiAndMulticastLocks()
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        prefs.edit().putBoolean(PREF_MANUAL_STOP, false).apply()
        MeshRestartReceiver.cancelRestart(applicationContext)

        ensureAllNotificationChannels(this)
        isRunning = true
        // Keep Wi-Fi awake across screen-off / doze whenever Mesh Auto-Pilot is active.
        acquireWifiAndMulticastLocks()

        when (action) {
            ACTION_HANDOVER_TO_FLUTTER -> {
                isFlutterUiActive = true
                stopBackgroundSockets()
                unregisterBleHardwareWakeup()
                refreshForegroundNotification()
                return START_STICKY
            }

            ACTION_RECLAIM_FROM_FLUTTER -> {
                isFlutterUiActive = false
                refreshForegroundNotification()
                registerBleHardwareWakeup()
                startBackgroundSocketsIfNeeded()
                return START_STICKY
            }

            ACTION_WAKEUP_PULSE -> {
                val reason = intent.getStringExtra(EXTRA_WAKEUP_REASON).orEmpty()
                // Short 20s wake lock so Wi-Fi/UDP transfer finishes cleanly without draining battery.
                acquireWakeLock(durationMs = 20_000L)
                loadPersistedPrefs()
                val status = if (reason.isNotEmpty()) {
                    "Wakeup Transfer ($reason)"
                } else {
                    "Wakeup Transfer"
                }
                startCompatForeground(
                    buildServiceNotification(
                        peerCount = lastPeerCount,
                        relayedCount = lastRelayedCount,
                        extenderOn = lastExtenderOn,
                        rescueMode = lastRescueMode,
                        wakeupStatus = status
                    )
                )
                if (isFlutterUiActive) {
                    stopBackgroundSockets()
                    unregisterBleHardwareWakeup()
                } else {
                    registerBleHardwareWakeup()
                    startBackgroundSocketsIfNeeded()
                }
                return START_STICKY
            }
        }

        if (intent != null && intent.hasExtra(EXTRA_PEER_COUNT)) {
            lastPeerCount = intent.getIntExtra(EXTRA_PEER_COUNT, 0)
            lastRelayedCount = intent.getIntExtra(EXTRA_RELAYED_COUNT, 0)
            lastExtenderOn = intent.getBooleanExtra(EXTRA_EXTENDER_ON, true)
            lastRescueMode = intent.getBooleanExtra(EXTRA_RESCUE_MODE, false)
            prefs.edit()
                .putInt(PREF_PEER_COUNT, lastPeerCount)
                .putInt(PREF_RELAYED_COUNT, lastRelayedCount)
                .putBoolean(PREF_EXTENDER_ON, lastExtenderOn)
                .putBoolean(PREF_RESCUE_MODE, lastRescueMode)
                .apply()
        } else {
            loadPersistedPrefs()
        }

        if (action == ACTION_BOOT || action == ACTION_RESTART || intent == null) {
            if (!isMainActivityAlive) {
                isFlutterUiActive = false
            }
        }

        if (lastRescueMode && !isFlutterUiActive) {
            acquireWakeLock(durationMs = 12 * 60 * 60 * 1000L)
        } else {
            // Normal standby keeps CPU asleep; wake locks are acquired on active RX and WifiLock keeps NIC awake.
            releaseWakeLock()
        }

        startCompatForeground(
            buildServiceNotification(
                peerCount = lastPeerCount,
                relayedCount = lastRelayedCount,
                extenderOn = lastExtenderOn,
                rescueMode = lastRescueMode
            )
        )
        if (isFlutterUiActive) {
            stopBackgroundSockets()
            unregisterBleHardwareWakeup()
        } else {
            registerBleHardwareWakeup()
            startBackgroundSocketsIfNeeded()
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        isFlutterUiActive = false
        isMainActivityAlive = false
        if (!isManuallyStopped(applicationContext)) {
            // 1. Schedule immediate 1-second AlarmManager restart in case OEM kills the process.
            MeshRestartReceiver.scheduleRestart(applicationContext, delayMs = 800L)
            // 2. Immediately claim UDP 45456, TCP 45455 & BLE hardware filter if OS keeps service alive.
            acquireWifiAndMulticastLocks()
            registerBleHardwareWakeup()
            startBackgroundSocketsIfNeeded()
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        isRunning = false
        if (activeInstance === this) {
            activeInstance = null
        }
        mainHandler.removeCallbacks(callAutoCancelRunnable)
        stopBackgroundSockets()
        unregisterBleHardwareWakeup()
        releaseWifiAndMulticastLocks()
        releaseWakeLock()
        if (!isManuallyStopped(applicationContext)) {
            MeshRestartReceiver.scheduleRestart(applicationContext, delayMs = 1000L)
        }
        super.onDestroy()
    }

    private fun loadPersistedPrefs() {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        lastPeerCount = prefs.getInt(PREF_PEER_COUNT, 0)
        lastRelayedCount = prefs.getInt(PREF_RELAYED_COUNT, 0)
        lastExtenderOn = prefs.getBoolean(PREF_EXTENDER_ON, true)
        lastRescueMode = prefs.getBoolean(PREF_RESCUE_MODE, false)
    }

    private fun refreshForegroundNotification() {
        loadPersistedPrefs()
        startCompatForeground(
            buildServiceNotification(
                peerCount = lastPeerCount,
                relayedCount = lastRelayedCount,
                extenderOn = lastExtenderOn,
                rescueMode = lastRescueMode,
                wakeupStatus = if (!isFlutterUiActive) "Background Socket + BLE Standby" else null
            )
        )
    }

    private fun startCompatForeground(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val fgsTypes = resolveAllowedForegroundTypes(this)
            ServiceCompat.startForeground(this, SERVICE_NOTIFICATION_ID, notification, fgsTypes)
        } else {
            startForeground(SERVICE_NOTIFICATION_ID, notification)
        }
    }

    @SuppressLint("MissingPermission")
    private fun registerBleHardwareWakeup() {
        if (isFlutterUiActive) return
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return
        val adapter = bm.adapter ?: return
        if (!adapter.isEnabled) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val scanner = adapter.bluetoothLeScanner ?: return
        val pi = BleWakeupReceiver.buildPendingIntent(applicationContext)
        val filters = BleWakeupReceiver.buildHardwareOffloadFilters()
        val settings = BleWakeupReceiver.buildLowPowerSettings()
        runCatching {
            runCatching { scanner.stopScan(pi) }
            scanner.startScan(filters, settings, pi)
        }
    }

    @SuppressLint("MissingPermission")
    private fun unregisterBleHardwareWakeup() {
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return
        val adapter = bm.adapter ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val scanner = adapter.bluetoothLeScanner ?: return
        val pi = BleWakeupReceiver.buildPendingIntent(applicationContext)
        runCatching { scanner.stopScan(pi) }
    }

    private fun startBackgroundSocketsIfNeeded() {
        if (isFlutterUiActive) return
        if (bgListenersRunning.compareAndSet(false, true)) {
            acquireWifiAndMulticastLocks()
            tcpClientPool = Executors.newCachedThreadPool()
            udpThread = Thread({ runUdpListenerLoop() }, "MeshBg-Udp").apply {
                isDaemon = true
                start()
            }
            tcpThread = Thread({ runTcpAcceptLoop() }, "MeshBg-Tcp").apply {
                isDaemon = true
                start()
            }
        }
    }

    private fun stopBackgroundSockets() {
        bgListenersRunning.set(false)
        runCatching { udpSocket?.close() }
        udpSocket = null
        runCatching { tcpServer?.close() }
        tcpServer = null
        runCatching { udpThread?.interrupt() }
        udpThread = null
        runCatching { tcpThread?.interrupt() }
        tcpThread = null
        runCatching { tcpClientPool?.shutdownNow() }
        tcpClientPool = null
    }

    private fun runUdpListenerLoop() {
        var boundSock: MulticastSocket? = null
        for (attempt in 0 until 6) {
            if (!bgListenersRunning.get() || isFlutterUiActive) return
            for (port in UDP_FALLBACK_PORTS) {
                val sock = runCatching {
                    MulticastSocket(null).apply {
                        reuseAddress = true
                        broadcast = true
                        bind(InetSocketAddress(port))
                    }
                }.getOrNull()
                if (sock != null) {
                    boundSock = sock
                    break
                }
            }
            if (boundSock != null) break
            // Brief wait if Flutter's RawDatagramSocket is still releasing port 45456.
            runCatching { Thread.sleep(200L) }
        }
        val sock = boundSock ?: return
        udpSocket = sock
        runCatching {
            @Suppress("DEPRECATION")
            sock.joinGroup(InetAddress.getByName(MULTICAST_GROUP))
        }

        val buf = ByteArray(65535)
        while (bgListenersRunning.get() && !isFlutterUiActive && !sock.isClosed) {
            val packet = DatagramPacket(buf, buf.size)
            try {
                sock.receive(packet)
            } catch (_: Throwable) {
                break
            }
            val remoteIp = packet.address?.hostAddress.orEmpty()
            if (remoteIp.isEmpty() || isLocalInterfaceIp(remoteIp)) continue
            val len = packet.length
            if (len <= 0) continue
            acquireWakeLock(durationMs = 4_000L)
            val raw = String(packet.data, packet.offset, len, Charsets.UTF_8)
            handleWireTextMessage(raw, remoteIp, packet.port)
        }
        runCatching { sock.close() }
        if (udpSocket === sock) udpSocket = null
    }

    private fun runTcpAcceptLoop() {
        var boundServer: ServerSocket? = null
        for (attempt in 0 until 6) {
            if (!bgListenersRunning.get() || isFlutterUiActive) return
            for (port in TCP_FALLBACK_PORTS) {
                val srv = runCatching {
                    ServerSocket().apply {
                        reuseAddress = true
                        bind(InetSocketAddress(port))
                    }
                }.getOrNull()
                if (srv != null) {
                    boundServer = srv
                    break
                }
            }
            if (boundServer != null) break
            runCatching { Thread.sleep(200L) }
        }
        val server = boundServer ?: return
        tcpServer = server
        while (bgListenersRunning.get() && !isFlutterUiActive && !server.isClosed) {
            val client = try {
                server.accept()
            } catch (_: Throwable) {
                break
            }
            val pool = tcpClientPool
            if (pool == null || pool.isShutdown) {
                runCatching { client.close() }
                break
            }
            pool.execute { handleTcpClient(client) }
        }
        runCatching { server.close() }
        if (tcpServer === server) tcpServer = null
    }

    private fun handleTcpClient(client: Socket) {
        val remoteIp = client.inetAddress?.hostAddress.orEmpty()
        val remotePort = client.port
        runCatching {
            client.soTimeout = 10_000
            client.tcpNoDelay = true
            val input = DataInputStream(client.getInputStream())
            while (bgListenersRunning.get() && !isFlutterUiActive) {
                val frameLen = try {
                    input.readInt()
                } catch (_: EOFException) {
                    break
                }
                if (frameLen <= 0 || frameLen > MAX_TCP_FRAME_BYTES) break
                val payloadBytes = ByteArray(frameLen)
                input.readFully(payloadBytes)
                acquireWakeLock(durationMs = 4_000L)
                val jsonStr = String(payloadBytes, Charsets.UTF_8)
                handleMeshPacketJson(jsonStr, remoteIp, remotePort)
            }
        }
        runCatching { client.close() }
    }

    private fun handleWireTextMessage(msg: String, senderIp: String, senderPort: Int) {
        if (isFlutterUiActive) return
        when {
            msg.startsWith("MESHCHAT_SIGNAL|") -> {
                handleUdpSignal(
                    msg.substring("MESHCHAT_SIGNAL|".length),
                    senderIp,
                    senderPort
                )
            }
            msg.startsWith("MESHCHAT_PKT|") -> {
                handleMeshPacketJson(
                    msg.substring("MESHCHAT_PKT|".length),
                    senderIp,
                    senderPort
                )
            }
            msg.startsWith("SOS_STOP|") -> {
                val parts = msg.split("|")
                if (parts.size >= 2) {
                    val sender = parts[1].trim().lowercase()
                    val selfUser = MeshBgPacketStore.readActiveUsername(applicationContext)
                    if (sender.isNotEmpty() && sender != selfUser) {
                        val meta = MeshBgPacketStore.readPeerMeta(applicationContext, selfUser, sender)
                        if (meta?.isBlocked == true) return
                        MeshBgPacketStore.savePacket(
                            context = applicationContext,
                            id = "sos_stop:$sender:${System.currentTimeMillis() / 2000}",
                            kind = "sos_stop",
                            senderId = sender,
                            senderName = meta?.displayName ?: sender,
                            conversationKey = "sos:$sender",
                            packetFormat = "sos_stop_wire",
                            rawPayload = msg,
                            senderIp = senderIp,
                            senderPort = senderPort,
                            receivedAtMs = System.currentTimeMillis(),
                        )
                        cancelUrgentNotification("sos:$sender")
                    }
                }
            }
            msg.startsWith("SOS|") -> {
                val parts = msg.split("|")
                if (parts.size >= 9) {
                    val alertId = parts[1].trim().ifEmpty { "sos_${System.currentTimeMillis()}" }
                    val sender = parts[2].trim().lowercase()
                    val senderName = parts[3].trim().ifEmpty { sender }
                    val bat = parts[8].trim().toIntOrNull() ?: 100
                    val scope = if (parts.size >= 11) parts[10].trim().lowercase() else "public_all"
                    val targets = if (parts.size >= 12) {
                        parts[11].split(",").map { it.trim().lowercase() }.filter { it.isNotEmpty() }
                    } else {
                        emptyList()
                    }
                    handleIncomingSosAlertBg(
                        alertId = alertId,
                        sender = sender,
                        senderName = senderName,
                        batteryPercent = bat,
                        scope = scope,
                        targetFriends = targets,
                        packetFormat = "sos_wire",
                        rawPayload = msg,
                        senderIp = senderIp,
                        senderPort = senderPort,
                    )
                }
            }
            msg.startsWith("{") && msg.endsWith("}") -> {
                val obj = runCatching { JSONObject(msg) }.getOrNull() ?: return
                if (obj.optString("type") == "PRESENCE") return
                if (obj.has("packetId") && obj.has("type")) {
                    handleMeshPacketJson(msg, senderIp, senderPort)
                }
            }
            // MESHCHAT_BEACON, MESHCHAT_PRESENCE, PEER_OFFLINE intentionally ignored in deep sleep
            // to preserve the <= 12% daily battery budget.
        }
    }

    private fun handleUdpSignal(rawJson: String, senderIp: String, senderPort: Int) {
        val selfUser = MeshBgPacketStore.readActiveUsername(applicationContext)
        val obj = runCatching { JSONObject(rawJson) }.getOrNull() ?: return
        val type = obj.optString("type")
        val senderId = obj.optString("senderId").trim().lowercase()
        val receiverId = obj.optString("receiverId").trim().lowercase()
        if (senderId.isEmpty() || senderId == selfUser) return
        if (receiverId.isNotEmpty() && selfUser.isNotEmpty() && receiverId != selfUser) return

        val peerMeta = MeshBgPacketStore.readPeerMeta(applicationContext, selfUser, senderId)
        if (peerMeta?.isBlocked == true) return
        val displayName = obj.optString("senderName").trim()
            .ifEmpty { peerMeta?.displayName ?: senderId }

        if (type == "CALL_INVITE" || type == "CALL_VIDEO_INVITE") {
            if (peerMeta != null && !peerMeta.isFriend) return
            val nowMs = System.currentTimeMillis()
            val pktTs = obj.optLong("timestamp", 0L)
            if (pktTs > 0L && (nowMs - pktTs) > CALL_INVITE_EXPIRY_MS) return
            val callId = obj.optString("callId").ifEmpty { "sig_call_${senderId}_$nowMs" }
            if (!markPacketSeen("sig:$callId")) return
            val isVideo = type == "CALL_VIDEO_INVITE" || obj.optBoolean("isVideo", false)
            val replyUdpPort = obj.optInt("udpPort", 45456).let { if (it > 0) it else 45456 }

            acquireWakeLock(durationMs = 25_000L)
            // Store call only transiently in memory (max 25s); NEVER persist to SQLite queue.
            transientIncomingCall = TransientIncomingCall(
                id = callId,
                senderId = senderId,
                senderName = displayName,
                packetFormat = "signal",
                rawPayload = rawJson,
                senderIp = senderIp,
                senderPort = replyUdpPort,
                isVideo = isVideo,
                receivedAtMs = nowMs,
            )
            scheduleCallAutoCancel(callId = callId, senderId = senderId)
            showIncomingCallNotification(
                context = applicationContext,
                senderId = senderId,
                senderName = displayName,
                callId = callId,
                isVideo = isVideo,
                hopCount = 1,
                silent = false,
            )
        } else if (type == "CALL_DECLINE" || type == "CALL_END") {
            val endedCallId = obj.optString("callId").trim().ifEmpty { null }
            cancelIncomingCallNotification(applicationContext, senderId, endedCallId)
        }
    }

    private fun handleMeshPacketJson(jsonStr: String, senderIp: String, senderPort: Int) {
        if (isFlutterUiActive) return
        val obj = runCatching { JSONObject(jsonStr) }.getOrNull() ?: return
        val packetId = obj.optString("packetId").ifEmpty {
            obj.optString("id")
        }
        val type = obj.optString("type").trim()
        val senderId = obj.optString("senderId").ifEmpty { obj.optString("originPeerId") }
            .trim().lowercase()
        val receiverId = obj.optString("receiverId").ifEmpty { obj.optString("targetPeerId") }
            .trim().lowercase()
        if (packetId.isEmpty() || type.isEmpty() || senderId.isEmpty()) return

        val selfUser = MeshBgPacketStore.readActiveUsername(applicationContext)
        if (senderId == selfUser) return

        // Skip non-alert control/realtime packets while UI is closed.
        when (type) {
            "presence", "presencePing", "ack", "typing", "pingCheck",
            "routeReq", "routeRep", "routeErr", "voicePcm", "videoFrame",
            "peerGpsSync", "peerOffline", "videoChunk", "fileChunk" -> return
        }

        val peerMeta = MeshBgPacketStore.readPeerMeta(applicationContext, selfUser, senderId)
        if (peerMeta?.isBlocked == true) return

        val groupId = obj.optString("groupId").trim()
        val isBroadcast = receiverId == "*" || receiverId == "all" || receiverId.isEmpty()
        val isForSelf = selfUser.isEmpty() || receiverId == selfUser

        if (type == "groupMsg" || type == "groupMessage" || type == "GROUP_MSG") {
            val membersArr = obj.optJSONArray("groupMembers")
            val envelopesObj = obj.optJSONObject("memberEnvelopes")
            val inMembers = if (membersArr != null && selfUser.isNotEmpty()) {
                (0 until membersArr.length()).any {
                    membersArr.optString(it).trim().lowercase() == selfUser
                }
            } else {
                false
            }
            val inEnvelopes = envelopesObj != null && selfUser.isNotEmpty() && envelopesObj.has(selfUser)
            if (!isBroadcast && !isForSelf && !inMembers && !inEnvelopes) return
        } else if (!isBroadcast && !isForSelf &&
            type != "sosAlert" && type != "SOS_ALERT" &&
            type != "sosStop"
        ) {
            // Do not notify user for transit packets destined for another hop unless cached for foreground.
            return
        }

        if (!markPacketSeen(packetId)) return
        if (MeshBgPacketStore.hasPacket(applicationContext, packetId)) return
        if (MeshBgPacketStore.isMessageAlreadyInMainDb(applicationContext, packetId)) return

        val senderName = obj.optString("senderName").trim()
            .ifEmpty { peerMeta?.displayName ?: senderId }
        val hopCount = obj.optInt("hopCount", 0).let { if (it < 0) 1 else it + 1 }

        when (type) {
            "callOffer", "videoCallOffer", "CALL_INVITE", "CALL_VIDEO_INVITE" -> {
                if (peerMeta != null && !peerMeta.isFriend) return
                val nowMs = System.currentTimeMillis()
                val pktTs = obj.optLong("timestamp", 0L)
                if (pktTs > 0L && (nowMs - pktTs) > CALL_INVITE_EXPIRY_MS) return
                val isVideo = type == "videoCallOffer" ||
                    type == "CALL_VIDEO_INVITE" ||
                    obj.optBoolean("isVideo", false)
                val replyUdpPort = obj.optInt("senderUdpPort", senderPort).let { if (it > 0) it else 45456 }
                acquireWakeLock(durationMs = 25_000L)
                // Hold call only in memory (max 25s); never persist call offers to SQLite storage.
                transientIncomingCall = TransientIncomingCall(
                    id = packetId,
                    senderId = senderId,
                    senderName = senderName,
                    packetFormat = "mesh_pkt",
                    rawPayload = jsonStr,
                    senderIp = senderIp,
                    senderPort = replyUdpPort,
                    isVideo = isVideo,
                    receivedAtMs = nowMs,
                )
                scheduleCallAutoCancel(callId = packetId, senderId = senderId)
                showIncomingCallNotification(
                    context = applicationContext,
                    senderId = senderId,
                    senderName = senderName,
                    callId = packetId,
                    isVideo = isVideo,
                    hopCount = hopCount,
                    silent = false,
                )
            }

            "callDecline", "callEnd", "videoCallDecline", "videoCallEnd", "CALL_DECLINE", "CALL_END" -> {
                val endedCallId = obj.optString("ackForPacketId")
                    .ifEmpty { obj.optString("callId") }
                    .trim()
                    .ifEmpty { null }
                cancelIncomingCallNotification(applicationContext, senderId, endedCallId)
            }

            "sosAlert", "SOS_ALERT" -> {
                val metaObj = obj.optString("metadataJson").let { rawMeta ->
                    if (rawMeta.isNotEmpty()) runCatching { JSONObject(rawMeta) }.getOrNull() else null
                }
                val alertId = metaObj?.optString("alertId")?.takeIf { it.isNotEmpty() } ?: packetId
                val scope = metaObj?.optString("sosScope")?.trim()?.lowercase() ?: "public_all"
                val bat = metaObj?.optInt("batteryPercent", 100) ?: 100
                val targets = mutableListOf<String>()
                metaObj?.optJSONArray("targetFriendIds")?.let { arr ->
                    for (i in 0 until arr.length()) {
                        arr.optString(i).trim().lowercase().takeIf { it.isNotEmpty() }?.let {
                            targets.add(it)
                        }
                    }
                }
                handleIncomingSosAlertBg(
                    alertId = alertId,
                    sender = senderId,
                    senderName = senderName,
                    batteryPercent = bat,
                    scope = scope,
                    targetFriends = targets,
                    packetFormat = "mesh_pkt",
                    rawPayload = jsonStr,
                    senderIp = senderIp,
                    senderPort = senderPort,
                )
            }

            "sosStop" -> {
                MeshBgPacketStore.savePacket(
                    context = applicationContext,
                    id = packetId,
                    kind = "sos_stop",
                    senderId = senderId,
                    senderName = senderName,
                    conversationKey = "sos:$senderId",
                    packetFormat = "mesh_pkt",
                    rawPayload = jsonStr,
                    senderIp = senderIp,
                    senderPort = senderPort,
                    receivedAtMs = System.currentTimeMillis(),
                )
                cancelUrgentNotification("sos:$senderId")
            }

            "text", "CHAT", "image", "voiceNote", "VOICE_NOTE", "pollCreate", "fileStart", "videoStart" -> {
                acquireWakeLock(durationMs = 15_000L)
                val convKey = if (groupId.isNotEmpty()) "group:$groupId" else senderId
                val preview = buildChatPreviewText(obj, type)
                MeshBgPacketStore.savePacket(
                    context = applicationContext,
                    id = packetId,
                    kind = "chat",
                    senderId = senderId,
                    senderName = senderName,
                    conversationKey = convKey,
                    packetFormat = "mesh_pkt",
                    rawPayload = jsonStr,
                    senderIp = senderIp,
                    senderPort = senderPort,
                    receivedAtMs = System.currentTimeMillis(),
                )
                if (peerMeta?.isMuted != true) {
                    val title = if (groupId.isNotEmpty()) {
                        val gName = obj.optString("groupName").ifBlank { "Mesh Group" }
                        "$senderName in $gName"
                    } else {
                        senderName
                    }
                    showIncomingMessageNotification(
                        conversationKey = convKey,
                        title = title,
                        body = preview,
                    )
                }
            }

            "groupMsg", "groupMessage", "GROUP_MSG" -> {
                if (groupId.isEmpty()) return
                acquireWakeLock(durationMs = 15_000L)
                val convKey = "group:$groupId"
                val gName = obj.optString("groupName").ifBlank { "Mesh Group" }
                val preview = buildGroupPreviewText(obj, selfUser)
                MeshBgPacketStore.savePacket(
                    context = applicationContext,
                    id = packetId,
                    kind = "group",
                    senderId = senderId,
                    senderName = senderName,
                    conversationKey = convKey,
                    packetFormat = "mesh_pkt",
                    rawPayload = jsonStr,
                    senderIp = senderIp,
                    senderPort = senderPort,
                    receivedAtMs = System.currentTimeMillis(),
                )
                showIncomingMessageNotification(
                    conversationKey = convKey,
                    title = "$senderName in $gName",
                    body = preview,
                )
            }
        }
    }

    private fun handleIncomingSosAlertBg(
        alertId: String,
        sender: String,
        senderName: String,
        batteryPercent: Int,
        scope: String,
        targetFriends: List<String>,
        packetFormat: String,
        rawPayload: String,
        senderIp: String,
        senderPort: Int,
    ) {
        val selfUser = MeshBgPacketStore.readActiveUsername(applicationContext)
        if (sender.isEmpty() || sender == selfUser) return
        val meta = MeshBgPacketStore.readPeerMeta(applicationContext, selfUser, sender)
        if (meta?.isBlocked == true) return
        if (scope == "friends_only" || scope == "friendsOnly") {
            val isFriend = meta?.isFriend == true
            val isTarget = selfUser.isNotEmpty() && targetFriends.contains(selfUser)
            if (!isFriend && !isTarget) return
        }
        if (!markPacketSeen("sos:$alertId")) return
        if (MeshBgPacketStore.hasPacket(applicationContext, "sos_$alertId")) return

        acquireWakeLock(durationMs = 15_000L)
        MeshBgPacketStore.savePacket(
            context = applicationContext,
            id = "sos_$alertId",
            kind = "sos",
            senderId = sender,
            senderName = senderName,
            conversationKey = "sos:$sender",
            packetFormat = packetFormat,
            rawPayload = rawPayload,
            senderIp = senderIp,
            senderPort = senderPort,
            receivedAtMs = System.currentTimeMillis(),
        )

        val scopeLabel = if (scope == "public_all" || scope == "publicAll") {
            "Public Disaster SOS"
        } else {
            "Emergency SOS"
        }
        showIncomingSosNotification(
            senderId = sender,
            title = "🚨 $scopeLabel: $senderName",
            body = "Battery $batteryPercent% • Tap to open Tactical Radar"
        )
    }

    private fun buildChatPreviewText(obj: JSONObject, type: String): String {
        val msgKind = obj.optString("messageKind")
        val fileName = obj.optString("fileName")
        val iv = obj.optString("iv")
        val payload = obj.optString("encryptedPayload")
        return when {
            type == "voiceNote" || type == "VOICE_NOTE" || msgKind == "audio" -> "🎤 Voice message"
            type == "image" || msgKind == "image" -> "📷 Photo"
            type == "videoStart" || msgKind == "video" ->
                if (fileName.isNotEmpty()) "🎥 Video: $fileName" else "🎥 Video"
            type == "fileStart" || msgKind == "file" ->
                if (fileName.isNotEmpty()) "📎 File: $fileName" else "📎 File attachment"
            msgKind == "location" -> "📍 Shared location pin"
            type == "pollCreate" || msgKind == "poll" -> "📊 Poll"
            iv == "plain" && payload.isNotEmpty() -> {
                runCatching {
                    String(Base64.decode(payload, Base64.DEFAULT), Charsets.UTF_8)
                        .takeIf { it.isNotBlank() }
                }.getOrNull() ?: "💬 New message"
            }
            else -> "💬 New encrypted message"
        }
    }

    private fun buildGroupPreviewText(obj: JSONObject, selfUser: String): String {
        val msgKind = obj.optString("messageKind")
        if (msgKind == "audio") return "🎤 Voice message"
        if (msgKind == "image") return "📷 Photo"
        if (msgKind == "location") return "📍 Shared location pin"
        val envelopes = obj.optJSONObject("memberEnvelopes")
        val myEnv = if (selfUser.isNotEmpty()) envelopes?.optJSONObject(selfUser) else null
        if (myEnv != null && myEnv.optString("alg") == "b64") {
            val cipher = myEnv.optString("c")
            if (cipher.isNotEmpty()) {
                val decoded = runCatching {
                    String(Base64.decode(cipher, Base64.DEFAULT), Charsets.UTF_8)
                }.getOrNull()
                if (!decoded.isNullOrBlank()) return decoded
            }
        }
        return "💬 New group message"
    }

    private fun markPacketSeen(key: String): Boolean {
        synchronized(seenPacketIds) {
            if (seenPacketIds.containsKey(key)) return false
            seenPacketIds[key] = System.currentTimeMillis()
            return true
        }
    }

    private fun scheduleCallAutoCancel(callId: String, senderId: String) {
        mainHandler.removeCallbacks(callAutoCancelRunnable)
        mainHandler.postDelayed({
            if (activeCallId == callId || activeCallPeerId == senderId) {
                cancelIncomingCallNotification(applicationContext, senderId, callId)
            }
        }, CALL_INVITE_EXPIRY_MS)
    }

    @SuppressLint("MissingPermission")
    private fun showIncomingMessageNotification(
        conversationKey: String,
        title: String,
        body: String,
    ) {
        if (!canPostNotifications(this)) return
        ensureAllNotificationChannels(this)
        val openPending = buildLaunchPendingIntent(
            context = this,
            conversationKey = conversationKey,
            actionType = "chat",
            requestCode = (conversationKey.hashCode() and 0x7FFF) + 1000
        )
        val notif = NotificationCompat.Builder(this, MSG_CHANNEL_ID)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setContentIntent(openPending)
            .build()

        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(conversationKey.hashCode() and 0x7FFFFFFF, notif)
    }

    @SuppressLint("MissingPermission")
    private fun showIncomingSosNotification(
        senderId: String,
        title: String,
        body: String,
    ) {
        if (!canPostNotifications(this)) return
        ensureAllNotificationChannels(this)
        val convKey = "sos:$senderId"
        val openPending = buildLaunchPendingIntent(
            context = this,
            conversationKey = convKey,
            actionType = "sos",
            requestCode = ("sos_$senderId".hashCode() and 0x7FFF) + 3000
        )
        val notif = NotificationCompat.Builder(this, URGENT_CHANNEL_ID)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setFullScreenIntent(openPending, true)
            .setContentIntent(openPending)
            .build()

        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(("urgent_$convKey").hashCode() and 0x7FFFFFFF, notif)
    }

    private fun cancelUrgentNotification(key: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(("urgent_$key").hashCode() and 0x7FFFFFFF)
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

    private fun acquireWifiAndMulticastLocks() {
        runCatching {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                ?: return
            if (wifiLock == null) {
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wm.createWifiLock(mode, "MeshChat::BgWifiLock")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (wifiLock?.isHeld != true) {
                wifiLock?.acquire()
            }
            if (multicastLock == null) {
                multicastLock = wm.createMulticastLock("MeshChat::BgMulticastLock")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (multicastLock?.isHeld != true) {
                multicastLock?.acquire()
            }
        }
    }

    private fun releaseWifiAndMulticastLocks() {
        runCatching {
            if (wifiLock?.isHeld == true) {
                wifiLock?.release()
            }
        }
        runCatching {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        }
    }

    private fun buildServiceNotification(
        peerCount: Int,
        relayedCount: Int,
        extenderOn: Boolean,
        rescueMode: Boolean,
        wakeupStatus: String? = null,
    ): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?: Intent(this, MainActivity::class.java)
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val title = if (isFlutterUiActive) {
            "MeshChat Ready"
        } else {
            "MeshChat Ready • Background Listener Active"
        }
        val role = when {
            wakeupStatus != null -> wakeupStatus
            isFlutterUiActive -> "Flutter Mesh Engine Active"
            rescueMode -> "Disaster Rescue Relay"
            extenderOn -> "Background UDP + BLE Standby"
            else -> "Low-Power Background Standby"
        }
        return NotificationCompat.Builder(this, SERVICE_CHANNEL_ID)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText("$role • $peerCount active peers • $relayedCount packets relayed")
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setOngoing(true)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openIntent)
            .build()
    }

    private fun isLocalInterfaceIp(ip: String): Boolean {
        return runCatching {
            val ifaces = NetworkInterface.getNetworkInterfaces() ?: return false
            while (ifaces.hasMoreElements()) {
                val addrs = ifaces.nextElement().inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && addr.hostAddress == ip) {
                        return true
                    }
                }
            }
            false
        }.getOrDefault(false)
    }

    companion object {
        private const val PREFS_NAME = "meshchat_bg_service_prefs"
        private const val PREF_MANUAL_STOP = "manual_stop"
        private const val PREF_PEER_COUNT = "peer_count"
        private const val PREF_RELAYED_COUNT = "relayed_count"
        private const val PREF_EXTENDER_ON = "extender_on"
        private const val PREF_RESCUE_MODE = "rescue_mode"

        private const val SERVICE_CHANNEL_ID = "meshchat_bg_channel"
        private const val MSG_CHANNEL_ID = "meshchat_bg_messages_v2"
        private const val URGENT_CHANNEL_ID = "meshchat_bg_urgent_v2"
        private const val URGENT_SILENT_CHANNEL_ID = "meshchat_bg_urgent_silent_v1"
        private const val SERVICE_NOTIFICATION_ID = 4102
        private const val CALL_INVITE_EXPIRY_MS = 25_000L

        private const val MULTICAST_GROUP = "239.255.77.77"
        private const val MAX_TCP_FRAME_BYTES = 1_500_000
        private val UDP_FALLBACK_PORTS = intArrayOf(45456, 45457, 45458, 45459)
        private val TCP_FALLBACK_PORTS = intArrayOf(45455, 45456, 45457, 45458, 45459)

        const val ACTION_START_OR_UPDATE = "com.meshchat.app.MESH_START_OR_UPDATE"
        const val ACTION_WAKEUP_PULSE = "com.meshchat.app.MESH_WAKEUP_PULSE"
        const val ACTION_RESTART = "com.meshchat.app.MESH_RESTART"
        const val ACTION_BOOT = "com.meshchat.app.MESH_BOOT"
        const val ACTION_HANDOVER_TO_FLUTTER = "com.meshchat.app.MESH_HANDOVER_TO_FLUTTER"
        const val ACTION_RECLAIM_FROM_FLUTTER = "com.meshchat.app.MESH_RECLAIM_FROM_FLUTTER"
        const val ACTION_STOP = "com.meshchat.app.MESH_STOP"
        const val ACTION_ANSWER_CALL = "answer_call"

        const val EXTRA_PEER_COUNT = "peer_count"
        const val EXTRA_RELAYED_COUNT = "relayed_count"
        const val EXTRA_EXTENDER_ON = "extender_on"
        const val EXTRA_RESCUE_MODE = "rescue_mode"
        const val EXTRA_WAKEUP_REASON = "wakeup_reason"
        const val EXTRA_LAUNCH_CONVERSATION = "mesh_launch_conversation"
        const val EXTRA_LAUNCH_ACTION = "mesh_launch_action"
        const val EXTRA_CALL_ID = "mesh_call_id"

        data class TransientIncomingCall(
            val id: String,
            val senderId: String,
            val senderName: String,
            val packetFormat: String,
            val rawPayload: String,
            val senderIp: String,
            val senderPort: Int,
            val isVideo: Boolean,
            val receivedAtMs: Long,
        )

        @Volatile
        var activeInstance: MeshBackgroundService? = null

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var isFlutterUiActive: Boolean = false

        @Volatile
        var isMainActivityAlive: Boolean = false

        @Volatile
        private var lastBleAlertMs: Long = 0L

        @Volatile
        private var bgRingtone: Ringtone? = null

        @Volatile
        private var screenWakeLock: PowerManager.WakeLock? = null

        fun stopBackgroundRingtone() {
            runCatching { bgRingtone?.stop() }
            bgRingtone = null
            runCatching {
                if (screenWakeLock?.isHeld == true) screenWakeLock?.release()
            }
            screenWakeLock = null
        }

        private fun startBackgroundRingtone(context: Context) {
            runCatching {
                if (bgRingtone?.isPlaying == true) return
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                    ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                bgRingtone = RingtoneManager.getRingtone(context.applicationContext, uri)?.apply {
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

        @Suppress("DEPRECATION")
        private fun wakeScreenForIncomingCall(context: Context) {
            runCatching {
                val pm = context.applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                    ?: return
                if (screenWakeLock == null) {
                    screenWakeLock = pm.newWakeLock(
                        PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                            PowerManager.ACQUIRE_CAUSES_WAKEUP or
                            PowerManager.ON_AFTER_RELEASE,
                        "MeshChat::IncomingCallScreenWake"
                    ).apply {
                        setReferenceCounted(false)
                    }
                }
                screenWakeLock?.acquire(8_000L)
            }
        }

        @Volatile
        private var transientIncomingCall: TransientIncomingCall? = null

        @Volatile
        private var activeCallNotificationId: Int = 0

        @Volatile
        private var activeCallPeerId: String? = null

        @Volatile
        private var activeCallId: String? = null

        private fun canPostNotifications(context: Context): Boolean {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                return ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS
                ) == PackageManager.PERMISSION_GRANTED
            }
            return true
        }

        fun ensureAllNotificationChannels(context: Context) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            val serviceChannel = NotificationChannel(
                SERVICE_CHANNEL_ID,
                "MeshChat Offline Mesh Background Service",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps offline Wi-Fi/BLE relay & message listeners alive when the app is closed."
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
            manager.createNotificationChannel(serviceChannel)

            val msgSoundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val msgAudioAttr = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val msgChannel = NotificationChannel(
                MSG_CHANNEL_ID,
                "Incoming Offline Messages (Background)",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Heads-up alerts for messages & voice notes arriving while MeshChat is closed."
                enableVibration(true)
                setSound(msgSoundUri, msgAudioAttr)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            manager.createNotificationChannel(msgChannel)

            val ringSoundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            val callAudioAttr = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val urgentChannel = NotificationChannel(
                URGENT_CHANNEL_ID,
                "Incoming Offline Calls & SOS (Background)",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Full-screen heads-up alerts for calls and SOS beacons while MeshChat is closed."
                enableVibration(true)
                setSound(ringSoundUri, callAudioAttr)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            manager.createNotificationChannel(urgentChannel)

            val urgentSilentChannel = NotificationChannel(
                URGENT_SILENT_CHANNEL_ID,
                "Incoming Offline Calls (Foreground UI Active)",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Heads-up CallStyle controls while MeshChat active ringtone is playing."
                enableVibration(false)
                setSound(null, null)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            manager.createNotificationChannel(urgentSilentChannel)
        }

        private fun buildLaunchPendingIntent(
            context: Context,
            conversationKey: String,
            actionType: String,
            callId: String = "",
            requestCode: Int,
        ): PendingIntent {
            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(EXTRA_LAUNCH_CONVERSATION, conversationKey)
                putExtra(EXTRA_LAUNCH_ACTION, actionType)
                if (callId.isNotEmpty()) {
                    putExtra(EXTRA_CALL_ID, callId)
                }
            }
            return PendingIntent.getActivity(
                context,
                requestCode,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun buildIncomingCallPendingIntent(
            context: Context,
            conversationKey: String,
            callerName: String,
            callId: String,
            isVideo: Boolean,
            autoAnswer: Boolean,
            requestCode: Int,
        ): PendingIntent {
            val callIntent = Intent(context, IncomingCallActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
                putExtra(EXTRA_LAUNCH_CONVERSATION, conversationKey)
                putExtra(IncomingCallActivity.EXTRA_CALLER_NAME, callerName)
                putExtra(EXTRA_CALL_ID, callId)
                putExtra(IncomingCallActivity.EXTRA_IS_VIDEO, isVideo)
                putExtra(IncomingCallActivity.EXTRA_AUTO_ANSWER, autoAnswer)
            }
            return PendingIntent.getActivity(
                context,
                requestCode,
                callIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        @SuppressLint("MissingPermission")
        fun showIncomingCallNotification(
            context: Context,
            senderId: String,
            senderName: String,
            callId: String,
            isVideo: Boolean,
            hopCount: Int,
            silent: Boolean = false,
        ) {
            val appCtx = context.applicationContext
            if (!canPostNotifications(appCtx)) return
            ensureAllNotificationChannels(appCtx)

            val cleanSenderId = senderId.trim().lowercase()
            val convKey = cleanSenderId.ifEmpty { "call" }
            val callerLabel = senderName.trim().ifEmpty {
                if (cleanSenderId.isNotEmpty()) "@$cleanSenderId" else "MeshChat Caller"
            }
            val hopsText = if (hopCount > 1) " • Mesh Relay ($hopCount Hops)" else ""
            val contentText = if (isVideo) {
                "Incoming Offline Mesh Video Call$hopsText"
            } else {
                "Incoming Offline Mesh Voice Call$hopsText"
            }

            val km = appCtx.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            val isLocked = km?.isKeyguardLocked == true
            val baseCode = ("call_${convKey}_$callId".hashCode() and 0x3FFF) + 2000
            // Always route fullScreenIntent to the isolated IncomingCallActivity so waking a locked phone
            // NEVER exposes MainActivity, chats, or settings.
            val isolatedOpenPending = buildIncomingCallPendingIntent(
                context = appCtx,
                conversationKey = convKey,
                callerName = callerLabel,
                callId = callId,
                isVideo = isVideo,
                autoAnswer = false,
                requestCode = baseCode,
            )
            val contentPending = if (isLocked) {
                isolatedOpenPending
            } else {
                buildLaunchPendingIntent(
                    context = appCtx,
                    conversationKey = convKey,
                    actionType = "call",
                    callId = callId,
                    requestCode = baseCode + 3,
                )
            }
            val answerPending = if (isLocked) {
                buildIncomingCallPendingIntent(
                    context = appCtx,
                    conversationKey = convKey,
                    callerName = callerLabel,
                    callId = callId,
                    isVideo = isVideo,
                    autoAnswer = true,
                    requestCode = baseCode + 1,
                )
            } else {
                buildLaunchPendingIntent(
                    context = appCtx,
                    conversationKey = convKey,
                    actionType = ACTION_ANSWER_CALL,
                    callId = callId,
                    requestCode = baseCode + 1,
                )
            }
            val declineIntent = Intent(appCtx, MeshCallActionReceiver::class.java).apply {
                action = MeshCallActionReceiver.ACTION_DECLINE_CALL
                putExtra(EXTRA_LAUNCH_CONVERSATION, convKey)
                putExtra(EXTRA_CALL_ID, callId)
                putExtra(MeshCallActionReceiver.EXTRA_IS_VIDEO, isVideo)
            }
            val declinePending = PendingIntent.getBroadcast(
                appCtx,
                baseCode + 2,
                declineIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val callerPerson = Person.Builder()
                .setName(callerLabel)
                .setImportant(true)
                .build()
            val callStyle = NotificationCompat.CallStyle.forIncomingCall(
                callerPerson,
                declinePending,
                answerPending
            ).setIsVideo(isVideo)

            val channelId = if (silent) URGENT_SILENT_CHANNEL_ID else URGENT_CHANNEL_ID
            val builder = NotificationCompat.Builder(appCtx, channelId)
                .setSmallIcon(appCtx.applicationInfo.icon)
                .setContentTitle(callerLabel)
                .setContentText(contentText)
                .setStyle(callStyle)
                .addPerson(callerPerson)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setAutoCancel(true)
                .setTimeoutAfter(CALL_INVITE_EXPIRY_MS)
                .setFullScreenIntent(isolatedOpenPending, true)
                .setContentIntent(contentPending)
            if (silent) {
                builder.setSilent(true)
            } else {
                builder.setDefaults(NotificationCompat.DEFAULT_ALL)
            }

            val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            // Dismiss any earlier BLE wakeup alert so CallStyle stands alone cleanly.
            nm.cancel(("ble_alert_call_$cleanSenderId").hashCode() and 0x7FFFFFFF)
            val notifId = ("urgent_$convKey").hashCode() and 0x7FFFFFFF
            activeCallNotificationId = notifId
            activeCallPeerId = cleanSenderId
            activeCallId = callId
            nm.notify(notifId, builder.build())

            if (!silent) {
                startBackgroundRingtone(appCtx)
            }
            val pm = appCtx.getSystemService(Context.POWER_SERVICE) as? PowerManager
            val screenOff = pm != null && !pm.isInteractive
            if (isLocked || screenOff || !isFlutterUiActive) {
                wakeScreenForIncomingCall(appCtx)
                runCatching {
                    val fullScreenIntent = Intent(appCtx, IncomingCallActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or
                            Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
                        putExtra(EXTRA_LAUNCH_CONVERSATION, convKey)
                        putExtra(IncomingCallActivity.EXTRA_CALLER_NAME, callerLabel)
                        putExtra(EXTRA_CALL_ID, callId)
                        putExtra(IncomingCallActivity.EXTRA_IS_VIDEO, isVideo)
                        putExtra(IncomingCallActivity.EXTRA_AUTO_ANSWER, false)
                    }
                    appCtx.startActivity(fullScreenIntent)
                }
            }
        }

        fun cancelIncomingCallNotification(
            context: Context,
            senderId: String? = null,
            callId: String? = null,
            closeLockScreenUi: Boolean = true,
        ) {
            stopBackgroundRingtone()
            val appCtx = context.applicationContext
            val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val cleanSender = senderId?.trim()?.lowercase().orEmpty()
            if (cleanSender.isNotEmpty()) {
                nm.cancel(("urgent_$cleanSender").hashCode() and 0x7FFFFFFF)
                nm.cancel(("ble_alert_call_$cleanSender").hashCode() and 0x7FFFFFFF)
            }
            val trackedId = activeCallNotificationId
            if (trackedId != 0) {
                nm.cancel(trackedId)
            }
            val cur = transientIncomingCall
            if (cur != null) {
                val matchesSender = cleanSender.isEmpty() || cur.senderId == cleanSender
                val matchesCall = callId.isNullOrBlank() || cur.id == callId
                if (matchesSender && matchesCall) {
                    transientIncomingCall = null
                }
            }
            if (cleanSender.isEmpty() || activeCallPeerId == cleanSender) {
                activeCallNotificationId = 0
                activeCallPeerId = null
                activeCallId = null
            }
            if (closeLockScreenUi) {
                IncomingCallActivity.finishIfActive(callId)
            }
        }

        fun handleDeclineFromNotification(
            context: Context,
            senderId: String,
            callId: String,
            isVideo: Boolean,
        ) {
            val appCtx = context.applicationContext
            val pending = transientIncomingCall
            cancelIncomingCallNotification(appCtx, senderId, callId, closeLockScreenUi = true)
            MainActivity.stopActiveRinging()
            if (pending != null && pending.senderIp.isNotEmpty()) {
                val selfUser = MeshBgPacketStore.readActiveUsername(appCtx)
                val declineType = if (isVideo) "CALL_VIDEO_DECLINE" else "CALL_DECLINE"
                val replyIp = pending.senderIp
                val replyPort = if (pending.senderPort > 0) pending.senderPort else 45456
                Thread {
                    runCatching {
                        val json = JSONObject().apply {
                            put("type", declineType)
                            put("callId", callId.ifEmpty { pending.id })
                            put("senderId", selfUser)
                            put("receiverId", senderId)
                            put("timestamp", System.currentTimeMillis())
                        }
                        val bytes = "MESHCHAT_SIGNAL|$json".toByteArray(Charsets.UTF_8)
                        DatagramSocket().use { sock ->
                            sock.send(DatagramPacket(bytes, bytes.size, InetAddress.getByName(replyIp), replyPort))
                        }
                    }
                }.start()
            }
        }

        fun consumeTransientIncomingCall(): Map<String, Any>? {
            val cur = transientIncomingCall
            transientIncomingCall = null
            if (cur == null) return null
            if ((System.currentTimeMillis() - cur.receivedAtMs) > CALL_INVITE_EXPIRY_MS) {
                return null
            }
            return mapOf(
                "id" to cur.id,
                "kind" to "call",
                "senderId" to cur.senderId,
                "senderName" to cur.senderName,
                "conversationKey" to cur.senderId,
                "packetFormat" to cur.packetFormat,
                "rawPayload" to cur.rawPayload,
                "senderIp" to cur.senderIp,
                "senderPort" to cur.senderPort,
                "receivedAtMs" to cur.receivedAtMs,
            )
        }

        fun isManuallyStopped(context: Context): Boolean {
            return context.applicationContext
                .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(PREF_MANUAL_STOP, false)
        }

        fun hasAnyMeshPermission(context: Context): Boolean {
            val locOk = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_FINE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED ||
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.ACCESS_COARSE_LOCATION
                ) == PackageManager.PERMISSION_GRANTED

            val nearbyWifiOk = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.NEARBY_WIFI_DEVICES
                ) == PackageManager.PERMISSION_GRANTED

            val btOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.BLUETOOTH_SCAN
                ) == PackageManager.PERMISSION_GRANTED ||
                    ContextCompat.checkSelfPermission(
                        context,
                        Manifest.permission.BLUETOOTH_CONNECT
                    ) == PackageManager.PERMISSION_GRANTED
            } else {
                locOk
            }
            return locOk || nearbyWifiOk || btOk
        }

        fun resolveAllowedForegroundTypes(context: Context): Int {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return 0
            var types = ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC

            val hasLoc = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_FINE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED ||
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.ACCESS_COARSE_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
            if (hasLoc) {
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            }

            val hasBt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.BLUETOOTH_SCAN
                ) == PackageManager.PERMISSION_GRANTED ||
                    ContextCompat.checkSelfPermission(
                        context,
                        Manifest.permission.BLUETOOTH_CONNECT
                    ) == PackageManager.PERMISSION_GRANTED ||
                    ContextCompat.checkSelfPermission(
                        context,
                        Manifest.permission.BLUETOOTH_ADVERTISE
                    ) == PackageManager.PERMISSION_GRANTED
            } else {
                true
            }
            val hasNearby = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.NEARBY_WIFI_DEVICES
                ) == PackageManager.PERMISSION_GRANTED
            if (hasBt || hasNearby || hasLoc) {
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            }
            return types
        }

        fun startOrUpdate(
            context: Context,
            peers: Int,
            relayed: Int,
            extenderOn: Boolean,
            rescueMode: Boolean = false,
        ) {
            val intent = Intent(context, MeshBackgroundService::class.java).apply {
                action = ACTION_START_OR_UPDATE
                putExtra(EXTRA_PEER_COUNT, peers)
                putExtra(EXTRA_RELAYED_COUNT, relayed)
                putExtra(EXTRA_EXTENDER_ON, extenderOn)
                putExtra(EXTRA_RESCUE_MODE, rescueMode)
            }
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun autoStartFromLauncher(context: Context) {
            if (isManuallyStopped(context)) return
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            startOrUpdate(
                context = context,
                peers = prefs.getInt(PREF_PEER_COUNT, 0),
                relayed = prefs.getInt(PREF_RELAYED_COUNT, 0),
                extenderOn = prefs.getBoolean(PREF_EXTENDER_ON, true),
                rescueMode = prefs.getBoolean(PREF_RESCUE_MODE, false),
            )
        }

        fun startFromRestart(context: Context) {
            if (!isMainActivityAlive) {
                isFlutterUiActive = false
            }
            val intent = Intent(context, MeshBackgroundService::class.java).apply {
                action = ACTION_RESTART
            }
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun startFromBoot(context: Context) {
            isFlutterUiActive = false
            isMainActivityAlive = false
            val intent = Intent(context, MeshBackgroundService::class.java).apply {
                action = ACTION_BOOT
            }
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun handoverToFlutter(context: Context) {
            isFlutterUiActive = true
            MeshRestartReceiver.cancelRestart(context)
            activeInstance?.stopBackgroundSockets()
            activeInstance?.unregisterBleHardwareWakeup()
            if (isManuallyStopped(context)) return
            val intent = Intent(context, MeshBackgroundService::class.java).apply {
                action = ACTION_HANDOVER_TO_FLUTTER
            }
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun reclaimFromFlutter(context: Context) {
            isFlutterUiActive = false
            if (isManuallyStopped(context)) return
            val intent = Intent(context, MeshBackgroundService::class.java).apply {
                action = ACTION_RECLAIM_FROM_FLUTTER
            }
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        fun pulseWakeupTransfer(context: Context, reason: String) {
            if (isManuallyStopped(context)) return
            val intent = Intent(context, MeshBackgroundService::class.java).apply {
                action = ACTION_WAKEUP_PULSE
                putExtra(EXTRA_WAKEUP_REASON, reason)
            }
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }

        @SuppressLint("MissingPermission")
        fun notifyBleWakeupAlert(context: Context, kind: String, peerTag: String) {
            if (isFlutterUiActive) return
            if (kind != "sos" && kind != "call") return
            val now = System.currentTimeMillis()
            if (now - lastBleAlertMs < 12_000L) return
            lastBleAlertMs = now

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                return
            }

            val who = if (peerTag.isNotEmpty()) "@$peerTag" else "Nearby friend"
            val convKey = if (kind == "sos") "sos:$peerTag" else peerTag
            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(EXTRA_LAUNCH_CONVERSATION, convKey)
                putExtra(EXTRA_LAUNCH_ACTION, kind)
            }
            val pi = PendingIntent.getActivity(
                context,
                ("ble_${kind}_$peerTag".hashCode() and 0x7FFF) + 4000,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val title = if (kind == "sos") {
                "🚨 Nearby SOS Beacon Detected ($who)"
            } else {
                "📞 Nearby Incoming Call Wakeup ($who)"
            }
            val body = "Detected via low-power Bluetooth wakeup — Tap to open MeshChat"

            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val notif = NotificationCompat.Builder(context, URGENT_CHANNEL_ID)
                .setSmallIcon(context.applicationInfo.icon)
                .setContentTitle(title)
                .setContentText(body)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(
                    if (kind == "call") NotificationCompat.CATEGORY_CALL
                    else NotificationCompat.CATEGORY_ALARM
                )
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setAutoCancel(true)
                .setFullScreenIntent(pi, true)
                .setContentIntent(pi)
                .build()
            nm.notify(("ble_alert_${kind}_$peerTag").hashCode() and 0x7FFFFFFF, notif)
        }

        fun stop(context: Context) {
            isRunning = false
            isFlutterUiActive = false
            context.applicationContext
                .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(PREF_MANUAL_STOP, true)
                .apply()
            MeshRestartReceiver.cancelRestart(context)
            val intent = Intent(context, MeshBackgroundService::class.java).apply {
                action = ACTION_STOP
            }
            runCatching { context.stopService(intent) }
        }
    }
}
