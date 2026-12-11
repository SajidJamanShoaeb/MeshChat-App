package com.meshchat.app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertisingSet
import android.bluetooth.le.AdvertisingSetCallback
import android.bluetooth.le.AdvertisingSetParameters
import android.bluetooth.le.BluetoothLeAdvertiser
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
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
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.net.wifi.WifiManager
import android.net.wifi.WpsInfo
import android.net.wifi.aware.AttachCallback
import android.net.wifi.aware.DiscoverySessionCallback
import android.net.wifi.aware.PeerHandle
import android.net.wifi.aware.PublishConfig
import android.net.wifi.aware.PublishDiscoverySession
import android.net.wifi.aware.SubscribeConfig
import android.net.wifi.aware.SubscribeDiscoverySession
import android.net.wifi.aware.WifiAwareManager
import android.net.wifi.aware.WifiAwareNetworkSpecifier
import android.net.wifi.aware.WifiAwareSession
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pManager
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceInfo
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceRequest
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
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
import java.io.ByteArrayOutputStream
import java.net.Inet6Address
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.PI
import kotlin.math.sin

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

    private var hotspotReservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var incomingRingtone: Ringtone? = null
    private var vibratorInstance: Vibrator? = null
    private val toneRunning = AtomicBoolean(false)
    private var toneThread: Thread? = null
    private var toneTrack: AudioTrack? = null

    private var codedAdvCallback: AdvertisingSetCallback? = null
    private var codedScanCallback: ScanCallback? = null
    private var codedAdvertisingActive = false
    private var codedScanningActive = false

    private var awareSession: WifiAwareSession? = null
    private var awarePublishSession: PublishDiscoverySession? = null
    private var awareSubscribeSession: SubscribeDiscoverySession? = null
    private var awareNetworkCallback: ConnectivityManager.NetworkCallback? = null
    private var awareSelfUsername: String = ""
    private var awareSelfPort: Int = 45454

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
                            } else {
                                eventSink?.success(mapOf("event" to "p2pDisconnected"))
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
                    "createWifiDirectGroup" -> {
                        createWifiDirectGroup(result)
                    }
                    "removeWifiDirectGroup" -> {
                        removeWifiDirectGroup()
                        result.success(true)
                    }
                    "getBlePhyCapabilities" -> {
                        result.success(getBlePhyCapabilities())
                    }
                    "startCodedPhyMesh" -> {
                        val username = call.argument<String>("username").orEmpty()
                        result.success(startCodedPhyMesh(username))
                    }
                    "stopCodedPhyMesh" -> {
                        stopCodedPhyMesh()
                        result.success(true)
                    }
                    "startWifiAware" -> {
                        val username = call.argument<String>("username").orEmpty()
                        val port = call.argument<Int>("port") ?: 45454
                        result.success(startWifiAware(username, port))
                    }
                    "stopWifiAware" -> {
                        stopWifiAware()
                        result.success(true)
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
                    "startIncomingRingtone" -> {
                        startIncomingRingtone()
                        result.success(true)
                    }
                    "startOutgoingDialTone" -> {
                        startOutgoingDialTone()
                        result.success(true)
                    }
                    "stopRingAndDialTones" -> {
                        stopRingAndDialTones()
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
    private fun createWifiDirectGroup(result: MethodChannel.Result) {
        initWifiP2p()
        val manager = wifiP2pManager
        val channel = p2pChannel
        if (manager == null || channel == null) {
            startLocalOnlyHotspotFallback(result)
            return
        }
        runCatching {
            manager.requestGroupInfo(channel) { existingGroup ->
                if (existingGroup != null && existingGroup.isGroupOwner &&
                    !existingGroup.networkName.isNullOrBlank() &&
                    !existingGroup.passphrase.isNullOrBlank()
                ) {
                    emitP2pGroupStarted(
                        existingGroup.networkName,
                        existingGroup.passphrase,
                        "192.168.49.1"
                    )
                    result.success(
                        mapOf(
                            "started" to true,
                            "ssid" to existingGroup.networkName,
                            "passphrase" to existingGroup.passphrase,
                            "ip" to "192.168.49.1"
                        )
                    )
                } else {
                    manager.createGroup(channel, object : WifiP2pManager.ActionListener {
                        override fun onSuccess() {
                            mainHandler.postDelayed({
                                runCatching {
                                    manager.requestGroupInfo(channel) { group ->
                                        if (group != null && !group.networkName.isNullOrBlank()) {
                                            emitP2pGroupStarted(
                                                group.networkName,
                                                group.passphrase.orEmpty(),
                                                "192.168.49.1"
                                            )
                                        }
                                    }
                                }
                            }, 350)
                            result.success(mapOf("started" to true))
                        }

                        override fun onFailure(reason: Int) {
                            startLocalOnlyHotspotFallback(result)
                        }
                    })
                }
            }
        }.onFailure {
            startLocalOnlyHotspotFallback(result)
        }
    }

    @SuppressLint("MissingPermission")
    private fun startLocalOnlyHotspotFallback(result: MethodChannel.Result) {
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        if (wm == null) {
            result.success(mapOf("started" to false))
            return
        }
        runCatching {
            hotspotReservation?.close()
            hotspotReservation = null
            wm.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation?) {
                    hotspotReservation = reservation
                    val ssid = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        reservation?.softApConfiguration?.ssid.orEmpty()
                    } else {
                        @Suppress("DEPRECATION")
                        reservation?.wifiConfiguration?.SSID.orEmpty()
                    }
                    val pwd = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        reservation?.softApConfiguration?.passphrase.orEmpty()
                    } else {
                        @Suppress("DEPRECATION")
                        reservation?.wifiConfiguration?.preSharedKey.orEmpty()
                    }
                    if (ssid.isNotBlank()) {
                        emitP2pGroupStarted(ssid, pwd, "192.168.43.1")
                    }
                    result.success(
                        mapOf(
                            "started" to ssid.isNotBlank(),
                            "ssid" to ssid,
                            "passphrase" to pwd,
                            "ip" to "192.168.43.1"
                        )
                    )
                }

                override fun onFailed(reason: Int) {
                    result.success(mapOf("started" to false, "reason" to reason))
                }
            }, mainHandler)
        }.onFailure {
            result.success(mapOf("started" to false))
        }
    }

    private fun emitP2pGroupStarted(ssid: String, passphrase: String, gwIp: String) {
        mainHandler.post {
            eventSink?.success(
                mapOf(
                    "event" to "p2pGroupStarted",
                    "ssid" to ssid,
                    "passphrase" to passphrase,
                    "groupOwnerIp" to gwIp,
                    "isGroupOwner" to true
                )
            )
        }
    }

    @SuppressLint("MissingPermission")
    private fun removeWifiDirectGroup() {
        runCatching { hotspotReservation?.close() }
        hotspotReservation = null
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        runCatching { manager.removeGroup(channel, null) }
    }

    private fun getBlePhyCapabilities(): Map<String, Any> {
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter
        val coded = adapter?.isLeCodedPhySupported ?: false
        val ext = adapter?.isLeExtendedAdvertisingSupported ?: false
        return mapOf(
            "codedPhySupported" to coded,
            "extendedAdvSupported" to ext,
            "activePhy" to if (coded) "LE_CODED (S=8)" else "LE_1M"
        )
    }

    @SuppressLint("MissingPermission")
    private fun startCodedPhyMesh(username: String): Map<String, Any> {
        stopCodedPhyMesh()
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter ?: return mapOf("codedPhy" to false, "started" to false)
        val codedSupported = adapter.isLeCodedPhySupported && adapter.isLeExtendedAdvertisingSupported
        if (!codedSupported) {
            return mapOf("codedPhy" to false, "started" to false)
        }
        val bleAdv = adapter.bluetoothLeAdvertiser
        val bleScan = adapter.bluetoothLeScanner
        val serviceUuid = ParcelUuid(UUID.fromString("6d657368-0000-1000-8000-00805f9b34fb"))

        if (bleAdv != null) {
            val clean = username.replace(Regex("[^a-zA-Z0-9_-]"), "").take(16)
            val tag = "MC_$clean".toByteArray(Charsets.UTF_8)
            val params = AdvertisingSetParameters.Builder()
                .setLegacyMode(false)
                .setConnectable(true)
                .setScannable(false)
                .setInterval(AdvertisingSetParameters.INTERVAL_MEDIUM)
                .setTxPowerLevel(AdvertisingSetParameters.TX_POWER_HIGH)
                .setPrimaryPhy(BluetoothDevice.PHY_LE_CODED)
                .setSecondaryPhy(BluetoothDevice.PHY_LE_CODED)
                .build()
            val data = AdvertiseData.Builder()
                .setIncludeDeviceName(false)
                .addServiceUuid(serviceUuid)
                .addServiceData(serviceUuid, tag)
                .build()
            val advCb = object : AdvertisingSetCallback() {
                override fun onAdvertisingSetStarted(
                    advertisingSet: AdvertisingSet?,
                    txPower: Int,
                    status: Int
                ) {
                    codedAdvertisingActive = (status == ADVERTISE_SUCCESS)
                }
            }
            codedAdvCallback = advCb
            runCatching {
                bleAdv.startAdvertisingSet(params, data, null, null, null, advCb)
            }
        }

        if (bleScan != null) {
            val settings = ScanSettings.Builder()
                .setLegacy(false)
                .setPhy(ScanSettings.PHY_LE_ALL_SUPPORTED)
                .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
                .build()
            val scanCb = object : ScanCallback() {
                override fun onScanResult(callbackType: Int, result: ScanResult?) {
                    val res = result ?: return
                    val record = res.scanRecord ?: return
                    val svcData = record.getServiceData(serviceUuid)
                    val hasSvc = record.serviceUuids?.any {
                        it.uuid.toString().equals(serviceUuid.uuid.toString(), ignoreCase = true)
                    } == true || svcData != null
                    val devName = record.deviceName.orEmpty()
                    if (!hasSvc && !devName.startsWith("MC_")) return

                    val tagStr = svcData?.toString(Charsets.UTF_8) ?: devName
                    val peerUser = if (tagStr.startsWith("MC_")) {
                        tagStr.substring(3).trim().lowercase()
                    } else {
                        ""
                    }
                    if (peerUser.isBlank()) return
                    val phyLabel = if (res.primaryPhy == BluetoothDevice.PHY_LE_CODED) {
                        "LE_CODED"
                    } else {
                        "LE_1M"
                    }
                    mainHandler.post {
                        eventSink?.success(
                            mapOf(
                                "event" to "bleCodedPeer",
                                "deviceId" to (res.device?.address ?: ""),
                                "username" to peerUser,
                                "rssi" to res.rssi,
                                "phy" to phyLabel
                            )
                        )
                    }
                }
            }
            codedScanCallback = scanCb
            runCatching {
                bleScan.startScan(null, settings, scanCb)
                codedScanningActive = true
            }
        }

        return mapOf(
            "codedPhy" to true,
            "started" to true,
            "txPower" to "TX_POWER_HIGH"
        )
    }

    @SuppressLint("MissingPermission")
    private fun stopCodedPhyMesh() {
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter
        codedAdvCallback?.let { cb ->
            runCatching { adapter?.bluetoothLeAdvertiser?.stopAdvertisingSet(cb) }
        }
        codedScanCallback?.let { cb ->
            runCatching { adapter?.bluetoothLeScanner?.stopScan(cb) }
        }
        codedAdvCallback = null
        codedScanCallback = null
        codedAdvertisingActive = false
        codedScanningActive = false
    }

    @SuppressLint("MissingPermission")
    private fun startWifiAware(username: String, port: Int): Map<String, Any> {
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_AWARE)) {
            return mapOf("supported" to false, "started" to false)
        }
        val awareManager = getSystemService(Context.WIFI_AWARE_SERVICE) as? WifiAwareManager
            ?: return mapOf("supported" to false, "started" to false)
        if (!awareManager.isAvailable) {
            return mapOf("supported" to true, "available" to false, "started" to false)
        }

        stopWifiAware()
        awareSelfUsername = username.trim().lowercase()
        awareSelfPort = port

        awareManager.attach(object : AttachCallback() {
            override fun onAttached(session: WifiAwareSession?) {
                if (session == null) return
                awareSession = session
                val infoBytes = "$awareSelfUsername|$awareSelfPort".toByteArray(Charsets.UTF_8)
                val pubConfig = PublishConfig.Builder()
                    .setServiceName("meshchat_nan")
                    .setServiceSpecificInfo(infoBytes)
                    .build()
                session.publish(pubConfig, object : DiscoverySessionCallback() {
                    override fun onPublishStarted(publishSession: PublishDiscoverySession) {
                        awarePublishSession = publishSession
                    }

                    override fun onMessageReceived(peerHandle: PeerHandle, message: ByteArray) {
                        handleWifiAwareMessage(peerHandle, message, isPublish = true)
                    }
                }, mainHandler)

                val subConfig = SubscribeConfig.Builder()
                    .setServiceName("meshchat_nan")
                    .build()
                session.subscribe(subConfig, object : DiscoverySessionCallback() {
                    override fun onSubscribeStarted(subscribeSession: SubscribeDiscoverySession) {
                        awareSubscribeSession = subscribeSession
                    }

                    override fun onServiceDiscovered(
                        peerHandle: PeerHandle,
                        serviceSpecificInfo: ByteArray,
                        matchFilter: MutableList<ByteArray>
                    ) {
                        val info = serviceSpecificInfo.toString(Charsets.UTF_8)
                        val parts = info.split("|")
                        val peerUser = parts.firstOrNull()?.trim()?.lowercase().orEmpty()
                        val peerPort = parts.getOrNull(1)?.toIntOrNull() ?: 45454
                        if (peerUser.isNotBlank() && peerUser != awareSelfUsername) {
                            runCatching {
                                awareSubscribeSession?.sendMessage(
                                    peerHandle,
                                    1,
                                    "$awareSelfUsername|$awareSelfPort".toByteArray(Charsets.UTF_8)
                                )
                            }
                            emitWifiAwarePeer(peerUser, null, peerPort)
                            requestWifiAwareNetworkIfSupported(awareSubscribeSession, peerHandle, peerUser, peerPort)
                        }
                    }

                    override fun onMessageReceived(peerHandle: PeerHandle, message: ByteArray) {
                        handleWifiAwareMessage(peerHandle, message, isPublish = false)
                    }
                }, mainHandler)
            }
        }, mainHandler)

        return mapOf("supported" to true, "available" to true, "started" to true)
    }

    private fun handleWifiAwareMessage(peerHandle: PeerHandle, message: ByteArray, isPublish: Boolean) {
        val text = message.toString(Charsets.UTF_8)
        val parts = text.split("|")
        val peerUser = parts.firstOrNull()?.trim()?.lowercase().orEmpty()
        val peerPort = parts.getOrNull(1)?.toIntOrNull() ?: 45454
        if (peerUser.isNotBlank() && peerUser != awareSelfUsername) {
            emitWifiAwarePeer(peerUser, null, peerPort)
            if (isPublish) {
                requestWifiAwareNetworkIfSupported(awarePublishSession, peerHandle, peerUser, peerPort)
            }
        }
    }

    private fun requestWifiAwareNetworkIfSupported(
        discoverySession: android.net.wifi.aware.DiscoverySession?,
        peerHandle: PeerHandle,
        peerUser: String,
        peerPort: Int
    ) {
        if (discoverySession == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        runCatching {
            val specifier = WifiAwareNetworkSpecifier.Builder(discoverySession, peerHandle)
                .setPort(peerPort)
                .build()
            val req = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI_AWARE)
                .setNetworkSpecifier(specifier)
                .build()
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                    val v4 = linkProperties.linkAddresses.firstOrNull {
                        it.address !is Inet6Address && !it.address.isLoopbackAddress
                    }?.address?.hostAddress
                    if (!v4.isNullOrBlank()) {
                        emitWifiAwarePeer(peerUser, v4, peerPort)
                    }
                }
            }
            awareNetworkCallback = cb
            cm.requestNetwork(req, cb)
        }
    }

    private fun emitWifiAwarePeer(username: String, ip: String?, port: Int) {
        mainHandler.post {
            eventSink?.success(
                mapOf(
                    "event" to "wifiAwarePeer",
                    "username" to username,
                    "ip" to (ip ?: ""),
                    "port" to port
                )
            )
        }
    }

    private fun stopWifiAware() {
        awareNetworkCallback?.let { cb ->
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            runCatching { cm?.unregisterNetworkCallback(cb) }
        }
        awareNetworkCallback = null
        runCatching { awarePublishSession?.close() }
        runCatching { awareSubscribeSession?.close() }
        runCatching { awareSession?.close() }
        awarePublishSession = null
        awareSubscribeSession = null
        awareSession = null
    }

    @SuppressLint("MissingPermission")
    private fun startIncomingRingtone() {
        stopRingAndDialTones()
        runCatching {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val rt = uri?.let { RingtoneManager.getRingtone(applicationContext, it) }
            if (rt != null) {
                rt.audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    rt.isLooping = true
                }
                rt.play()
                incomingRingtone = rt
            } else {
                startSynthesizedToneLoop(isIncoming = true)
            }
        }.onFailure {
            startSynthesizedToneLoop(isIncoming = true)
        }

        runCatching {
            val vib = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
            vibratorInstance = vib
            val pattern = longArrayOf(0, 450, 950)
            vib?.vibrate(VibrationEffect.createWaveform(pattern, 0))
        }
    }

    private fun startOutgoingDialTone() {
        stopRingAndDialTones()
        startSynthesizedToneLoop(isIncoming = false)
    }

    private fun startSynthesizedToneLoop(isIncoming: Boolean) {
        toneRunning.set(true)
        val sr = 16000
        val minBuf = AudioTrack.getMinBufferSize(
            sr,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(3200)
        val track = runCatching {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(
                            if (isIncoming) AudioAttributes.USAGE_NOTIFICATION_RINGTONE
                            else AudioAttributes.USAGE_VOICE_COMMUNICATION_SIGNALLING
                        )
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sr)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(minBuf)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
        }.getOrNull() ?: return

        if (track.state != AudioTrack.STATE_INITIALIZED) {
            runCatching { track.release() }
            return
        }
        toneTrack = track
        track.play()

        toneThread = Thread {
            val chunkSamples = 320 // 20ms
            val pcm = ShortArray(chunkSamples)
            var sampleIdx = 0L
            while (toneRunning.get()) {
                val cycleSamples = if (isIncoming) sr * 2 else (sr * 3.5).toInt()
                val activeSamples = if (isIncoming) (sr * 0.9).toInt() else (sr * 1.0).toInt()
                for (i in 0 until chunkSamples) {
                    val posInCycle = (sampleIdx % cycleSamples).toInt()
                    val sampleVal = if (posInCycle < activeSamples) {
                        val t = sampleIdx.toDouble() / sr
                        val env = if (posInCycle < 400) posInCycle / 400.0
                        else if (activeSamples - posInCycle < 400) (activeSamples - posInCycle) / 400.0
                        else 1.0
                        val wave = if (isIncoming) {
                            (sin(2.0 * PI * 659.25 * t) * 0.45 +
                                sin(2.0 * PI * 880.0 * t) * 0.35)
                        } else {
                            (sin(2.0 * PI * 440.0 * t) * 0.25 +
                                sin(2.0 * PI * 480.0 * t) * 0.25)
                        }
                        (wave * env * 14000).toInt().coerceIn(-32767, 32767)
                    } else {
                        0
                    }
                    pcm[i] = sampleVal.toShort()
                    sampleIdx++
                }
                if (!toneRunning.get()) break
                runCatching { track.write(pcm, 0, pcm.size) }
            }
        }.apply {
            isDaemon = true
            name = "MeshChatToneThread"
            start()
        }
    }

    private fun stopRingAndDialTones() {
        toneRunning.set(false)
        runCatching { incomingRingtone?.stop() }
        incomingRingtone = null
        runCatching { vibratorInstance?.cancel() }
        vibratorInstance = null
        runCatching { toneThread?.join(200) }
        toneThread = null
        runCatching {
            toneTrack?.pause()
            toneTrack?.flush()
            toneTrack?.stop()
            toneTrack?.release()
        }
        toneTrack = null
    }

    @SuppressLint("MissingPermission")
    private fun teardownWifiP2p() {
        if (receiverRegistered) {
            runCatching { unregisterReceiver(p2pReceiver) }
            receiverRegistered = false
        }
        removeWifiDirectGroup()
        stopCodedPhyMesh()
        stopWifiAware()
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        localServiceInfo?.let { runCatching { manager.removeLocalService(channel, it, null) } }
        serviceRequest?.let { runCatching { manager.removeServiceRequest(channel, it, null) } }
        runCatching { manager.stopPeerDiscovery(channel, null) }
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
        stopRingAndDialTones()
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
        stopRingAndDialTones()
        stopAudioRecord()
        stopAudioTrack()
        removeWifiDirectGroup()
        stopCodedPhyMesh()
        stopWifiAware()
        if (multicastLock?.isHeld == true) {
            runCatching { multicastLock?.release() }
        }
        if (receiverRegistered) {
            runCatching { unregisterReceiver(p2pReceiver) }
        }
        super.onDestroy()
    }
}
