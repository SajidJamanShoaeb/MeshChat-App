package com.meshchat.app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaMetadataRetriever
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.net.Uri
import java.io.ByteArrayOutputStream
import android.net.wifi.WifiManager
import android.net.wifi.WpsInfo
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pManager
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceInfo
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceRequest
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import com.google.android.gms.common.api.ResolvableApiException
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.LocationSettingsRequest
import com.google.android.gms.location.Priority
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {

    companion object {
        private const val REQ_LOCATION_ENABLE = 4801
        private const val REQ_WIFI_ENABLE = 4802
        private const val REQ_BLUETOOTH_ENABLE = 4803
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var micEventSink: EventChannel.EventSink? = null
    private var wifiP2pManager: WifiP2pManager? = null
    private var p2pChannel: WifiP2pManager.Channel? = null
    private var localServiceInfo: WifiP2pDnsSdServiceInfo? = null
    private var serviceRequest: WifiP2pDnsSdServiceRequest? = null
    private var receiverRegistered = false
    private var multicastLock: WifiManager.MulticastLock? = null

    private var audioTrack: AudioTrack? = null
    private val playerRunning = AtomicBoolean(false)
    private var playerThread: Thread? = null
    private val playQueue = ArrayBlockingQueue<ByteArray>(48)
    private var audioFocusRequest: AudioFocusRequest? = null
    private var speakerRoutingEnabled = true

    private var audioRecord: AudioRecord? = null
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null
    private val micRunning = AtomicBoolean(false)
    private var micThread: Thread? = null

    private var pendingLocationResult: MethodChannel.Result? = null
    private var pendingWifiResult: MethodChannel.Result? = null
    private var pendingBluetoothResult: MethodChannel.Result? = null

    private val p2pReceiver = object : BroadcastReceiver() {
        @SuppressLint("MissingPermission")
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION -> {
                    val state = intent.getIntExtra(
                        WifiP2pManager.EXTRA_WIFI_STATE,
                        WifiP2pManager.WIFI_P2P_STATE_DISABLED
                    )
                    eventSink?.success(
                        mapOf(
                            "event" to "p2pState",
                            "enabled" to (state == WifiP2pManager.WIFI_P2P_STATE_ENABLED)
                        )
                    )
                }
                WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION -> {
                    val manager = wifiP2pManager ?: return
                    val channel = p2pChannel ?: return
                    runCatching {
                        manager.requestConnectionInfo(channel) { info ->
                            if (info != null && info.groupFormed) {
                                eventSink?.success(
                                    mapOf(
                                        "event" to "p2pConnected",
                                        "isGroupOwner" to info.isGroupOwner,
                                        "groupOwnerIp" to (info.groupOwnerAddress?.hostAddress ?: "")
                                    )
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/wifi_p2p_events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/audio_mic")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    micEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    micEventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/wifi_p2p")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasDiscoveryPermissions" -> {
                        result.success(hasDiscoveryPermissions())
                    }
                    "initWifiP2p" -> {
                        initWifiP2p()
                        result.success(true)
                    }
                    "advertiseDnsSd" -> {
                        val username = call.argument<String>("username").orEmpty()
                        val displayName = call.argument<String>("displayName").orEmpty()
                        val fingerprint = call.argument<String>("fingerprint").orEmpty()
                        val port = call.argument<Int>("port") ?: 45454
                        advertiseDnsSd(username, displayName, fingerprint, port)
                        result.success(true)
                    }
                    "discoverDnsSd" -> {
                        discoverDnsSd()
                        result.success(true)
                    }
                    "connectPeer" -> {
                        val address = call.argument<String>("deviceAddress").orEmpty()
                        connectPeer(address)
                        result.success(true)
                    }
                    "acquireMulticastLock" -> {
                        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                        if (multicastLock == null) {
                            multicastLock = wifi?.createMulticastLock("MeshChatFlutterMdns")?.apply {
                                setReferenceCounted(false)
                            }
                        }
                        if (multicastLock?.isHeld == false) {
                            multicastLock?.acquire()
                        }
                        result.success(true)
                    }
                    "releaseMulticastLock" -> {
                        if (multicastLock?.isHeld == true) {
                            multicastLock?.release()
                        }
                        result.success(true)
                    }
                    "stopWifiP2p" -> {
                        teardownWifiP2p()
                        result.success(true)
                    }
                    "ensureLocationEnabled" -> {
                        ensureLocationEnabled(result)
                    }
                    "ensureWifiEnabled" -> {
                        ensureWifiEnabled(result)
                    }
                    "ensureBluetoothEnabled" -> {
                        ensureBluetoothEnabled(result)
                    }
                    "scanWifiSsids" -> {
                        result.success(scanNearbyWifiSsids())
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/service")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startForegroundMesh" -> {
                        val peers = call.argument<Int>("peerCount") ?: 0
                        val relayed = call.argument<Int>("relayedCount") ?: 0
                        val extenderOn = call.argument<Boolean>("extenderOn") ?: true
                        MeshRelayService.startOrUpdate(this, peers, relayed, extenderOn)
                        result.success(true)
                    }
                    "stopForegroundMesh" -> {
                        MeshRelayService.stop(this)
                        result.success(true)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        requestBatteryOptimizationExemption()
                        result.success(true)
                    }
                    "getBatteryTelemetry" -> {
                        result.success(readBatteryTelemetry())
                    }
                    "getVideoThumbnail" -> {
                        val path = call.argument<String>("path").orEmpty()
                        Thread {
                            val bytes = extractVideoThumbnailBytes(path)
                            mainHandler.post { result.success(bytes) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/audio_player")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val sampleRate = call.argument<Int>("sampleRate") ?: 16000
                        startAudioTrack(sampleRate)
                        result.success(true)
                    }
                    "writePcm" -> {
                        val bytes = call.argument<ByteArray>("pcm")
                        if (bytes != null && bytes.isNotEmpty() && playerRunning.get()) {
                            if (!playQueue.offer(bytes)) {
                                playQueue.poll()
                                playQueue.offer(bytes)
                            }
                        }
                        result.success(true)
                    }
                    "setSpeakerphone" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        speakerRoutingEnabled = enabled
                        configureAudioRoute(enabled)
                        result.success(true)
                    }
                    "stop" -> {
                        stopAudioTrack()
                        result.success(true)
                    }
                    "startMic" -> {
                        val sampleRate = call.argument<Int>("sampleRate") ?: 16000
                        val started = startAudioRecord(sampleRate)
                        result.success(started)
                    }
                    "stopMic" -> {
                        stopAudioRecord()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasDiscoveryPermissions(): Boolean {
        val fineLoc = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val nearbyWifi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.NEARBY_WIFI_DEVICES
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            false
        }
        val wifiOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            nearbyWifi || fineLoc
        } else {
            fineLoc
        }
        val bleOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.BLUETOOTH_SCAN
            ) == PackageManager.PERMISSION_GRANTED &&
                ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.BLUETOOTH_CONNECT
                ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        return wifiOk && bleOk
    }

    @SuppressLint("MissingPermission")
    private fun startAudioRecord(sampleRate: Int): Boolean {
        stopAudioRecord()
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }

        val frameBytes = 640
        val minBuf = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(frameBytes * 4)

        var rec = runCatching {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                minBuf
            )
        }.getOrNull()

        if (rec == null || rec.state != AudioRecord.STATE_INITIALIZED) {
            runCatching { rec?.release() }
            rec = runCatching {
                AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    sampleRate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    minBuf
                )
            }.getOrNull()
        }

        if (rec == null || rec.state != AudioRecord.STATE_INITIALIZED) {
            runCatching { rec?.release() }
            return false
        }

        runCatching {
            if (AcousticEchoCanceler.isAvailable()) {
                echoCanceler = AcousticEchoCanceler.create(rec.audioSessionId)?.apply {
                    enabled = true
                }
            }
            if (NoiseSuppressor.isAvailable()) {
                noiseSuppressor = NoiseSuppressor.create(rec.audioSessionId)?.apply {
                    enabled = true
                }
            }
        }

        audioRecord = rec
        micRunning.set(true)
        rec.startRecording()

        micThread = Thread {
            runCatching {
                android.os.Process.setThreadPriority(
                    android.os.Process.THREAD_PRIORITY_URGENT_AUDIO
                )
            }
            val buf = ByteArray(frameBytes)
            while (micRunning.get()) {
                val read = rec.read(buf, 0, buf.size)
                if (read > 0) {
                    val copy = buf.copyOf(read)
                    mainHandler.post {
                        micEventSink?.success(copy)
                    }
                }
            }
        }.apply {
            isDaemon = true
            name = "MeshChatMicThread"
            start()
        }
        return true
    }

    private fun stopAudioRecord() {
        micRunning.set(false)
        runCatching { micThread?.join(300) }
        micThread = null
        runCatching {
            echoCanceler?.release()
            noiseSuppressor?.release()
        }
        echoCanceler = null
        noiseSuppressor = null
        runCatching {
            audioRecord?.stop()
            audioRecord?.release()
        }
        audioRecord = null
    }

    private fun initWifiP2p() {
        val manager = (getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager).also {
            wifiP2pManager = it
        } ?: return
        if (p2pChannel == null) {
            p2pChannel = manager.initialize(this, mainLooper, null)
        }
        if (!receiverRegistered) {
            val filter = IntentFilter().apply {
                addAction(WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
            }
            ContextCompat.registerReceiver(this, p2pReceiver, filter, ContextCompat.RECEIVER_EXPORTED)
            receiverRegistered = true
        }
    }

    @SuppressLint("MissingPermission")
    private fun advertiseDnsSd(username: String, displayName: String, fingerprint: String, port: Int) {
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        localServiceInfo?.let { runCatching { manager.removeLocalService(channel, it, null) } }
        val info = WifiP2pDnsSdServiceInfo.newInstance(
            "_meshchat",
            "_meshchat._tcp",
            mapOf(
                "u" to username.take(24),
                "n" to displayName.take(28),
                "k" to fingerprint.take(14),
                "p" to port.toString()
            )
        )
        localServiceInfo = info
        runCatching { manager.addLocalService(channel, info, null) }
    }

    @SuppressLint("MissingPermission")
    private fun discoverDnsSd() {
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        manager.setDnsSdResponseListeners(
            channel,
            { _, _, _ -> },
            { fullDomainName, record, srcDevice ->
                if (!fullDomainName.contains("_meshchat", ignoreCase = true) && record["u"] == null) {
                    return@setDnsSdResponseListeners
                }
                val username = record["u"]?.trim().orEmpty()
                if (username.isBlank()) return@setDnsSdResponseListeners
                val displayName = record["n"]?.trim().orEmpty().ifBlank { username }
                val fingerprint = record["k"].orEmpty()
                val port = record["p"]?.toIntOrNull() ?: 45454
                mainHandler.post {
                    eventSink?.success(
                        mapOf(
                            "event" to "dnsSdPeer",
                            "deviceAddress" to srcDevice.deviceAddress,
                            "username" to username,
                            "displayName" to displayName,
                            "fingerprint" to fingerprint,
                            "port" to port
                        )
                    )
                }
            }
        )
        serviceRequest?.let { runCatching { manager.removeServiceRequest(channel, it, null) } }
        val req = WifiP2pDnsSdServiceRequest.newInstance()
        serviceRequest = req
        runCatching {
            manager.addServiceRequest(channel, req, object : WifiP2pManager.ActionListener {
                override fun onSuccess() {
                    runCatching { manager.discoverServices(channel, null) }
                }

                override fun onFailure(reason: Int) = Unit
            })
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectPeer(deviceAddress: String) {
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        val config = WifiP2pConfig().apply {
            this.deviceAddress = deviceAddress
            wps.setup = WpsInfo.PBC
        }
        runCatching { manager.connect(channel, config, null) }
    }

    @SuppressLint("MissingPermission")
    private fun teardownWifiP2p() {
        if (receiverRegistered) {
            runCatching { unregisterReceiver(p2pReceiver) }
            receiverRegistered = false
        }
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        localServiceInfo?.let { runCatching { manager.removeLocalService(channel, it, null) } }
        serviceRequest?.let { runCatching { manager.removeServiceRequest(channel, it, null) } }
        runCatching { manager.stopPeerDiscovery(channel, null) }
        runCatching { manager.removeGroup(channel, null) }
        localServiceInfo = null
        serviceRequest = null
    }

    @SuppressLint("BatteryLife")
    private fun requestBatteryOptimizationExemption() {
        val intent = Intent(
            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
            Uri.parse("package:$packageName")
        ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
        runCatching { startActivity(intent) }.onFailure {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        }
    }

    private fun readBatteryTelemetry(): Map<String, Any> {
        val batteryIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val percent = if (level >= 0 && scale > 0) (level * 100) / scale else 100
        val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        return mapOf(
            "batteryPercent" to percent,
            "isCharging" to isCharging,
            "isPowerSaveMode" to pm.isPowerSaveMode,
            "isIgnoringOptimizations" to pm.isIgnoringBatteryOptimizations(packageName)
        )
    }

    private fun startAudioTrack(sampleRate: Int) {
        stopAudioTrack()
        requestVoiceAudioFocus()
        configureAudioRoute(speakerRoutingEnabled)

        val minBuf = AudioTrack.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        val bufSize = (minBuf.coerceAtLeast(1920) * 2).coerceAtLeast(3840)

        val track = runCatching {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(bufSize)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                .build()
        }.getOrNull() ?: return

        if (track.state != AudioTrack.STATE_INITIALIZED) {
            runCatching { track.release() }
            return
        }

        track.play()
        audioTrack = track
        playQueue.clear()
        playerRunning.set(true)

        playerThread = Thread {
            runCatching {
                android.os.Process.setThreadPriority(
                    android.os.Process.THREAD_PRIORITY_URGENT_AUDIO
                )
            }
            while (playerRunning.get()) {
                val pcm = runCatching {
                    playQueue.poll(40, TimeUnit.MILLISECONDS)
                }.getOrNull() ?: continue
                runCatching {
                    track.write(pcm, 0, pcm.size, AudioTrack.WRITE_BLOCKING)
                }
            }
        }.apply {
            isDaemon = true
            name = "MeshChatPlayerThread"
            start()
        }
    }

    private fun stopAudioTrack() {
        playerRunning.set(false)
        playQueue.clear()
        runCatching { playerThread?.join(300) }
        playerThread = null
        runCatching {
            audioTrack?.pause()
            audioTrack?.flush()
            audioTrack?.stop()
            audioTrack?.release()
        }
        audioTrack = null
        abandonVoiceAudioFocus()
        resetAudioRoute()
    }

    private fun requestVoiceAudioFocus() {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        runCatching {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .build()
            audioFocusRequest = req
            am.requestAudioFocus(req)
        }
    }

    private fun abandonVoiceAudioFocus() {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        runCatching {
            audioFocusRequest?.let { am.abandonAudioFocusRequest(it) }
        }
        audioFocusRequest = null
    }

    private fun configureAudioRoute(speakerOn: Boolean) {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        runCatching {
            am.mode = AudioManager.MODE_IN_COMMUNICATION
            var routed = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val type = if (speakerOn) AudioDeviceInfo.TYPE_BUILTIN_SPEAKER else AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                val target = am.availableCommunicationDevices.firstOrNull { it.type == type }
                if (target != null) {
                    routed = am.setCommunicationDevice(target)
                }
            }
            if (!routed) {
                @Suppress("DEPRECATION")
                am.isSpeakerphoneOn = speakerOn
            }
        }
    }

    private fun resetAudioRoute() {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                am.clearCommunicationDevice()
            } else {
                @Suppress("DEPRECATION")
                am.isSpeakerphoneOn = false
            }
            am.mode = AudioManager.MODE_NORMAL
        }
    }

    private fun isLocationServiceEnabled(): Boolean {
        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
        return LocationManagerCompat.isLocationEnabled(lm)
    }

    private fun isWifiServiceEnabled(): Boolean {
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return false
        return wm.isWifiEnabled
    }

    private fun isBluetoothServiceEnabled(): Boolean {
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter ?: return true
        return adapter.isEnabled
    }

    private fun ensureLocationEnabled(result: MethodChannel.Result) {
        if (isLocationServiceEnabled()) {
            result.success(true)
            return
        }
        pendingLocationResult?.success(false)
        pendingLocationResult = result

        val locationRequest = LocationRequest.Builder(
            Priority.PRIORITY_BALANCED_POWER_ACCURACY,
            10_000L
        ).build()
        val settingsRequest = LocationSettingsRequest.Builder()
            .addLocationRequest(locationRequest)
            .setAlwaysShow(true)
            .build()

        LocationServices.getSettingsClient(this)
            .checkLocationSettings(settingsRequest)
            .addOnSuccessListener {
                val res = pendingLocationResult
                pendingLocationResult = null
                res?.success(isLocationServiceEnabled())
            }
            .addOnFailureListener { ex ->
                if (ex is ResolvableApiException) {
                    runCatching {
                        ex.startResolutionForResult(this, REQ_LOCATION_ENABLE)
                    }.onFailure {
                        openLocationSettingsFallback()
                    }
                } else {
                    openLocationSettingsFallback()
                }
            }
    }

    private fun openLocationSettingsFallback() {
        runCatching {
            startActivityForResult(
                Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS),
                REQ_LOCATION_ENABLE
            )
        }.onFailure {
            val res = pendingLocationResult
            pendingLocationResult = null
            res?.success(isLocationServiceEnabled())
        }
    }

    private fun ensureWifiEnabled(result: MethodChannel.Result) {
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        if (wm == null || wm.isWifiEnabled) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            pendingWifiResult?.success(false)
            pendingWifiResult = result
            runCatching {
                startActivityForResult(Intent(Settings.Panel.ACTION_WIFI), REQ_WIFI_ENABLE)
            }.onFailure {
                val res = pendingWifiResult
                pendingWifiResult = null
                res?.success(isWifiServiceEnabled())
            }
        } else {
            @Suppress("DEPRECATION")
            val enabled = runCatching { wm.setWifiEnabled(true) }.getOrDefault(false)
            result.success(enabled || wm.isWifiEnabled)
        }
    }

    @SuppressLint("MissingPermission")
    private fun ensureBluetoothEnabled(result: MethodChannel.Result) {
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter
        if (adapter == null || adapter.isEnabled) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(false)
            return
        }
        pendingBluetoothResult?.success(false)
        pendingBluetoothResult = result
        runCatching {
            startActivityForResult(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE), REQ_BLUETOOTH_ENABLE)
        }.onFailure {
            val res = pendingBluetoothResult
            pendingBluetoothResult = null
            res?.success(isBluetoothServiceEnabled())
        }
    }

    @SuppressLint("MissingPermission")
    private fun scanNearbyWifiSsids(): List<String> {
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            ?: return emptyList()
        runCatching {
            @Suppress("DEPRECATION")
            wm.startScan()
        }
        val list = runCatching { wm.scanResults }.getOrNull() ?: return emptyList()
        return list.mapNotNull { sr ->
            @Suppress("DEPRECATION")
            val raw = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                sr.wifiSsid?.toString()?.trim('"')
            } else {
                sr.SSID
            }
            raw?.takeIf { it.isNotBlank() }
        }.distinct()
    }

    private fun extractVideoThumbnailBytes(path: String): ByteArray? {
        if (path.isBlank()) return null
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val bmp = retriever.getFrameAtTime(500_000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: retriever.frameAtTime
                ?: return null
            val maxDim = 320
            val scale = minOf(maxDim.toFloat() / bmp.width, maxDim.toFloat() / bmp.height, 1f)
            val scaled = if (scale < 1f) {
                Bitmap.createScaledBitmap(
                    bmp,
                    (bmp.width * scale).toInt().coerceAtLeast(1),
                    (bmp.height * scale).toInt().coerceAtLeast(1),
                    true
                )
            } else {
                bmp
            }
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 70, out)
            if (scaled !== bmp) scaled.recycle()
            bmp.recycle()
            out.toByteArray()
        } catch (_: Throwable) {
            null
        } finally {
            runCatching { retriever.release() }
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQ_LOCATION_ENABLE -> {
                val res = pendingLocationResult
                pendingLocationResult = null
                res?.success(isLocationServiceEnabled())
            }
            REQ_WIFI_ENABLE -> {
                val res = pendingWifiResult
                pendingWifiResult = null
                res?.success(isWifiServiceEnabled())
            }
            REQ_BLUETOOTH_ENABLE -> {
                val res = pendingBluetoothResult
                pendingBluetoothResult = null
                res?.success(isBluetoothServiceEnabled())
            }
        }
    }

    override fun onDestroy() {
        pendingLocationResult = null
        pendingWifiResult = null
        pendingBluetoothResult = null
        stopAudioRecord()
        stopAudioTrack()
        if (multicastLock?.isHeld == true) {
            runCatching { multicastLock?.release() }
        }
        if (receiverRegistered) {
            runCatching { unregisterReceiver(p2pReceiver) }
        }
        super.onDestroy()
    }
}
