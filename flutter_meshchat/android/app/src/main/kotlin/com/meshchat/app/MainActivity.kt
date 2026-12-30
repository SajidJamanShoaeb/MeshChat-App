package com.meshchat.app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.AdvertisingSet
import android.bluetooth.le.AdvertisingSetCallback
import android.bluetooth.le.AdvertisingSetParameters
import android.bluetooth.le.BluetoothLeAdvertiser
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.app.DownloadManager
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.YuvImage
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.location.GnssStatus
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.Image
import android.media.ImageReader
import android.media.MediaMetadataRetriever
import android.media.MediaRecorder
import android.media.MediaScannerConnection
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
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.ParcelUuid
import android.os.PowerManager
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.provider.Settings
import android.telephony.PhoneStateListener
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import android.view.Surface
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.location.LocationManagerCompat
import com.google.android.gms.common.api.ResolvableApiException
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.LocationSettingsRequest
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.lang.ref.WeakReference
import java.net.Inet6Address
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.PI
import kotlin.math.sin

class MainActivity : FlutterFragmentActivity() {

    private data class PcmQueueItem(
        val data: ByteArray,
        val enqueuedElapsedMs: Long,
    )

    companion object {
        private const val REQ_LOCATION_ENABLE = 4801
        private const val REQ_WIFI_ENABLE = 4802
        private const val REQ_BLUETOOTH_ENABLE = 4803
        private const val REQ_NOTIFICATION_PERM = 4804

        @Volatile
        private var activeActivityRef: WeakReference<MainActivity>? = null

        fun stopActiveRinging() {
            val act = activeActivityRef?.get() ?: return
            act.mainHandler.post { act.stopRingAndDialTones() }
        }

        fun notifyCallDeclinedFromNotification(senderId: String, callId: String) {
            notifyCallActionFromLockScreen(action = "decline", senderId = senderId, callId = callId)
        }

        fun notifyCallActionFromLockScreen(action: String, senderId: String, callId: String) {
            val act = activeActivityRef?.get() ?: return
            act.mainHandler.post {
                if (action == "decline" || action == "end" || action == "accept") {
                    act.stopRingAndDialTones()
                }
                act.eventSink?.success(
                    mapOf(
                        "event" to "callAction",
                        "action" to action,
                        "senderId" to senderId,
                        "callId" to callId
                    )
                )
            }
        }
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
    private val playQueue = ArrayBlockingQueue<PcmQueueItem>(12)
    private var audioFocusRequest: AudioFocusRequest? = null
    private var speakerRoutingEnabled = true
    private val nativeVoiceEngine by lazy { NativeVoiceUdpEngine(this) }

    private var audioRecord: AudioRecord? = null
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null
    private val micRunning = AtomicBoolean(false)
    private var micThread: Thread? = null

    private var pendingLocationResult: MethodChannel.Result? = null
    private var pendingWifiResult: MethodChannel.Result? = null
    private var pendingBluetoothResult: MethodChannel.Result? = null
    private var pendingNotificationResult: MethodChannel.Result? = null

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
    private var bleWakeupFilterRegistered = false
    private var bleWakeupPendingIntent: android.app.PendingIntent? = null
    private var wakeupAdvCallback: AdvertiseCallback? = null
    private val wakeupAdvStopRunnable = Runnable { stopBleWakeupPulse() }

    private var awareSession: WifiAwareSession? = null
    private var awarePublishSession: PublishDiscoverySession? = null
    private var awareSubscribeSession: SubscribeDiscoverySession? = null
    private var awareNetworkCallback: ConnectivityManager.NetworkCallback? = null
    private var awareSelfUsername: String = ""
    private var awareSelfPort: Int = 45455

    private var compassEventSink: EventChannel.EventSink? = null
    private var sensorManager: SensorManager? = null
    private var compassListener: SensorEventListener? = null
    private val lastGravity = FloatArray(3)
    private val lastGeomagnetic = FloatArray(3)
    private var hasGravity = false
    private var hasGeomagnetic = false

    private var gpsEventSink: EventChannel.EventSink? = null
    private var gpsLocationManager: LocationManager? = null
    private var gpsLocationListener: LocationListener? = null
    private var gpsNetworkListener: LocationListener? = null
    private var gnssStatusCallback: Any? = null
    @Volatile private var gnssUsedCount: Int = 0
    @Volatile private var gnssVisibleCount: Int = 0
    @Volatile private var lastCachedGpsLocation: Location? = null
    @Volatile private var lastCachedGpsEmitMs: Long = 0L
    private val gpsPollingActive = AtomicBoolean(false)
    private var screenReceiverRegistered = false
    private var gsmCallMonitorRegistered = false
    private var telephonyCallback: Any? = null
    @Suppress("DEPRECATION")
    private var legacyPhoneListener: PhoneStateListener? = null
    private var alertWakeLock: PowerManager.WakeLock? = null
    private val discoveryPulseStopRunnable = Runnable {
        val manager = wifiP2pManager
        val channel = p2pChannel
        if (manager != null && channel != null) {
            runCatching { manager.stopPeerDiscovery(channel, null) }
        }
    }

    private val screenStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val isOn = when (intent?.action) {
                Intent.ACTION_SCREEN_ON -> true
                Intent.ACTION_SCREEN_OFF -> false
                else -> isDeviceScreenInteractive()
            }
            mainHandler.post {
                eventSink?.success(
                    mapOf(
                        "event" to "screenState",
                        "isScreenOn" to isOn
                    )
                )
            }
        }
    }

    private var sosVibrator: Vibrator? = null
    private val sosAlarmRunning = AtomicBoolean(false)
    private var sosAlarmThread: Thread? = null
    private var sosAlarmTrack: AudioTrack? = null

    private val rescueWhistleRunning = AtomicBoolean(false)
    private var rescueWhistleThread: Thread? = null
    private var rescueWhistleTrack: AudioTrack? = null
    private var torchCameraId: String? = null
    @Volatile private var torchActive: Boolean = false

    private var videoCameraSink: EventChannel.EventSink? = null
    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var cameraCaptureSession: CameraCaptureSession? = null
    private var cameraImageReader: ImageReader? = null
    private var cameraSensorOrientation: Int = 0
    private var cameraLensFront: Boolean = true
    private var cameraJpegQuality: Int = 44
    private var cameraTargetWidth: Int = 280
    private var cameraTargetHeight: Int = 210
    private val lastCameraFrameMs = AtomicLong(0L)
    private val cameraActive = AtomicBoolean(false)
    @Volatile private var pendingLaunchPayload: Map<String, String>? = null

    private fun captureLaunchPayload(intent: Intent?): Map<String, String>? {
        val conv = intent?.getStringExtra(MeshBackgroundService.EXTRA_LAUNCH_CONVERSATION)
            ?.trim()
            .orEmpty()
        if (conv.isEmpty()) return null
        val act = intent?.getStringExtra(MeshBackgroundService.EXTRA_LAUNCH_ACTION)
            ?.trim()
            .orEmpty()
        val callId = intent?.getStringExtra(MeshBackgroundService.EXTRA_CALL_ID)
            ?.trim()
            .orEmpty()
        if (act == MeshBackgroundService.ACTION_ANSWER_CALL || act == "call") {
            MeshBackgroundService.cancelIncomingCallNotification(
                applicationContext,
                conv,
                callId.ifEmpty { null }
            )
            if (act == MeshBackgroundService.ACTION_ANSWER_CALL) {
                stopRingAndDialTones()
            }
        }
        return mapOf(
            "conversationKey" to conv,
            "action" to act,
            "callId" to callId
        )
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        activeActivityRef = WeakReference(this)
        captureLaunchPayload(intent)?.let { pendingLaunchPayload = it }
        MeshBackgroundService.isMainActivityAlive = true
        MeshBackgroundService.isFlutterUiActive = true
        MeshRestartReceiver.cancelRestart(applicationContext)
        MeshBackgroundService.handoverToFlutter(this)
        MeshBackgroundService.autoStartFromLauncher(this)
    }

    override fun onResume() {
        super.onResume()
        activeActivityRef = WeakReference(this)
        MeshBackgroundService.isMainActivityAlive = true
        MeshBackgroundService.isFlutterUiActive = true
        MeshRestartReceiver.cancelRestart(applicationContext)
        MeshBackgroundService.autoStartFromLauncher(this)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = captureLaunchPayload(intent)
        if (payload != null) {
            pendingLaunchPayload = payload
            mainHandler.post {
                eventSink?.success(
                    mapOf(
                        "event" to "notificationLaunch",
                        "conversationKey" to (payload["conversationKey"] ?: ""),
                        "action" to (payload["action"] ?: ""),
                        "callId" to (payload["callId"] ?: "")
                    )
                )
            }
        }
    }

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
        registerScreenStateReceiver()
        registerGsmCallMonitor()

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

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/compass")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    compassEventSink = events
                    startCompassSensor()
                }

                override fun onCancel(arguments: Any?) {
                    stopCompassSensor()
                    compassEventSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/gps")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    gpsEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    gpsEventSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/video_camera")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    videoCameraSink = events
                }

                override fun onCancel(arguments: Any?) {
                    videoCameraSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "meshchat/ble_wakeup")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    BleWakeupReceiver.attachEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    BleWakeupReceiver.attachEventSink(null)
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
                        val port = call.argument<Int>("port") ?: 45455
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
                    "getWifiConnectionStatus" -> {
                        result.success(getWifiConnectionStatus())
                    }
                    "createWifiDirectGroup" -> {
                        createWifiDirectGroup(result)
                    }
                    "removeWifiDirectGroup" -> {
                        removeWifiDirectGroup()
                        result.success(true)
                    }
                    "triggerWifiDirectDiscoveryPulse" -> {
                        val durationMs = (call.argument<Number>("durationMs")?.toLong() ?: 2500L)
                            .coerceIn(1000L, 6000L)
                        result.success(triggerWifiDirectDiscoveryPulse(durationMs))
                    }
                    "releaseWifiDirectTransferSession" -> {
                        releaseWifiDirectTransferSession()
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
                    "registerBleWakeupFilter" -> {
                        result.success(registerBleWakeupFilter())
                    }
                    "unregisterBleWakeupFilter" -> {
                        unregisterBleWakeupFilter()
                        result.success(true)
                    }
                    "emitBleWakeupPulse" -> {
                        val username = call.argument<String>("username").orEmpty()
                        val flag = call.argument<Int>("flag") ?: BleWakeupReceiver.FLAG_CHAT
                        val durationMs = call.argument<Int>("durationMs") ?: 5000
                        result.success(emitBleWakeupPulse(username, flag, durationMs.toLong()))
                    }
                    "stopBleWakeupPulse" -> {
                        stopBleWakeupPulse()
                        result.success(true)
                    }
                    "startWifiAware" -> {
                        val username = call.argument<String>("username").orEmpty()
                        val port = call.argument<Int>("port") ?: 45455
                        result.success(startWifiAware(username, port))
                    }
                    "stopWifiAware" -> {
                        stopWifiAware()
                        result.success(true)
                    }
                    "saveMediaToPublicStorage" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val kind = call.argument<String>("kind").orEmpty()
                        val fileName = call.argument<String>("fileName").orEmpty()
                        Thread {
                            val res = saveMediaToPublicStorage(path, kind, fileName)
                            mainHandler.post { result.success(res) }
                        }.start()
                    }
                    "openSavedFile" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val mimeType = call.argument<String>("mimeType").orEmpty()
                        result.success(openSavedFile(path, mimeType))
                    }
                    "getCurrentLocation" -> {
                        fetchCurrentGpsLocation(result)
                    }
                    "startGpsPolling" -> {
                        result.success(startGpsPolling())
                    }
                    "stopGpsPolling" -> {
                        stopGpsPolling()
                        result.success(true)
                    }
                    "setTorchEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        result.success(setTorchEnabled(enabled))
                    }
                    "openMapLocation" -> {
                        val lat = call.argument<Double>("lat") ?: 0.0
                        val lng = call.argument<Double>("lng") ?: 0.0
                        val label = call.argument<String>("label").orEmpty()
                        result.success(openMapLocation(lat, lng, label))
                    }
                    "startVideoCamera" -> {
                        val front = call.argument<Boolean>("front") ?: true
                        val width = call.argument<Int>("width") ?: 280
                        val height = call.argument<Int>("height") ?: 210
                        val quality = call.argument<Int>("quality") ?: 44
                        result.success(startVideoCamera(front, width, height, quality))
                    }
                    "switchVideoCamera" -> {
                        val front = call.argument<Boolean>("front") ?: !cameraLensFront
                        result.success(
                            startVideoCamera(
                                front = front,
                                targetWidth = cameraTargetWidth,
                                targetHeight = cameraTargetHeight,
                                jpegQuality = cameraJpegQuality
                            )
                        )
                    }
                    "stopVideoCamera" -> {
                        stopVideoCamera()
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
                        val rescueMode = call.argument<Boolean>("rescueMode") ?: false
                        MeshBackgroundService.startOrUpdate(this, peers, relayed, extenderOn, rescueMode)
                        result.success(true)
                    }
                    "stopForegroundMesh" -> {
                        MeshBackgroundService.stop(this)
                        result.success(true)
                    }
                    "handoverBackgroundSocketsToFlutter" -> {
                        MeshBackgroundService.handoverToFlutter(this)
                        result.success(true)
                    }
                    "notifyFlutterNetworkStopped" -> {
                        MeshBackgroundService.reclaimFromFlutter(this)
                        result.success(true)
                    }
                    "consumeBackgroundCachedPackets" -> {
                        Thread {
                            val cached = MeshBgPacketStore.consumeAllPackets(applicationContext)
                            mainHandler.post { result.success(cached) }
                        }.start()
                    }
                    "consumePendingLaunchRoute" -> {
                        val route = pendingLaunchPayload
                        pendingLaunchPayload = null
                        result.success(route)
                    }
                    "consumeTransientIncomingCall" -> {
                        result.success(MeshBackgroundService.consumeTransientIncomingCall())
                    }
                    "showIncomingCallNotification" -> {
                        val senderId = call.argument<String>("peerUsername").orEmpty()
                        val senderName = call.argument<String>("peerDisplayName").orEmpty()
                        val callId = call.argument<String>("callId").orEmpty()
                        val isVideo = call.argument<Boolean>("isVideo") ?: false
                        val hopCount = call.argument<Int>("hopCount") ?: 1
                        val silent = call.argument<Boolean>("silent") ?: true
                        MeshBackgroundService.showIncomingCallNotification(
                            context = applicationContext,
                            senderId = senderId,
                            senderName = senderName,
                            callId = callId,
                            isVideo = isVideo,
                            hopCount = hopCount,
                            silent = silent,
                        )
                        result.success(true)
                    }
                    "cancelIncomingCallNotification" -> {
                        val senderId = call.argument<String>("peerUsername")
                        val callId = call.argument<String>("callId")
                        MeshBackgroundService.cancelIncomingCallNotification(
                            context = applicationContext,
                            senderId = senderId,
                            callId = callId,
                        )
                        result.success(true)
                    }
                    "syncIncomingCallUi" -> {
                        val phase = call.argument<String>("phase").orEmpty()
                        val callerName = call.argument<String>("callerName")
                        val callId = call.argument<String>("callId")
                        val isMuted = call.argument<Boolean>("isMuted") ?: false
                        val isSpeakerOn = call.argument<Boolean>("isSpeakerOn") ?: false
                        val durationSeconds = call.argument<Int>("durationSeconds") ?: 0
                        IncomingCallActivity.syncCallState(
                            phase = phase,
                            callerName = callerName,
                            callId = callId,
                            isMuted = isMuted,
                            isSpeakerOn = isSpeakerOn,
                            durationSeconds = durationSeconds,
                        )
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
                    "isScreenInteractive" -> {
                        result.success(isDeviceScreenInteractive())
                    }
                    "getHealthDiagnostics" -> {
                        result.success(collectHealthDiagnostics())
                    }
                    "requestNotificationPermission" -> {
                        requestNotificationPermission(result)
                    }
                    "shareAppApk" -> {
                        Thread {
                            val res = shareOfflineApk()
                            mainHandler.post { result.success(res) }
                        }.start()
                    }
                    "getOfflineInstallerInfo" -> {
                        Thread {
                            val res = getOfflineInstallerInfo()
                            mainHandler.post { result.success(res) }
                        }.start()
                    }
                    "shareAppViaBluetooth" -> {
                        Thread {
                            val res = shareOfflineApk(preferBluetooth = true)
                            mainHandler.post { result.success(res) }
                        }.start()
                    }
                    "openWifiHotspotSettings" -> {
                        result.success(openWifiHotspotSettings())
                    }
                    "startLocalOnlyHotspot" -> {
                        startLocalOnlyHotspotForShare(result)
                    }
                    "stopLocalOnlyHotspot" -> {
                        runCatching { hotspotReservation?.close() }
                        hotspotReservation = null
                        result.success(true)
                    }
                    "getVideoThumbnail" -> {
                        val path = call.argument<String>("path").orEmpty()
                        Thread {
                            val bytes = extractVideoThumbnailBytes(path)
                            mainHandler.post { result.success(bytes) }
                        }.start()
                    }
                    "wakeScreenForAlert" -> {
                        val durationMs = (call.argument<Number>("durationMs")?.toLong() ?: 3500L)
                            .coerceIn(1000L, 10000L)
                        result.success(wakeScreenForAlert(durationMs))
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
                            while (playQueue.size >= 6) {
                                playQueue.poll()
                            }
                            val item = PcmQueueItem(bytes, SystemClock.elapsedRealtime())
                            if (!playQueue.offer(item)) {
                                playQueue.poll()
                                playQueue.offer(item)
                            }
                        }
                        result.success(true)
                    }
                    "setSpeakerphone" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        speakerRoutingEnabled = enabled
                        if (nativeVoiceEngine.isActive()) {
                            nativeVoiceEngine.setSpeaker(enabled)
                        } else {
                            configureAudioRoute(enabled)
                        }
                        result.success(true)
                    }
                    "startNativeVoiceUdp" -> {
                        val targetIp = call.argument<String>("targetIp")
                        val targetPort = call.argument<Int>("targetPort")
                            ?: NativeVoiceUdpEngine.VOICE_PORT
                        val sampleRate = call.argument<Int>("sampleRate")
                            ?: NativeVoiceUdpEngine.SAMPLE_RATE_DEFAULT
                        val isSpeakerOn = call.argument<Boolean>("isSpeakerOn") ?: true
                        val isMuted = call.argument<Boolean>("isMuted") ?: false
                        speakerRoutingEnabled = isSpeakerOn
                        val bound = nativeVoiceEngine.start(
                            targetIp = targetIp,
                            targetPort = targetPort,
                            sampleRate = sampleRate,
                            isSpeakerOn = isSpeakerOn,
                            isMuted = isMuted,
                        )
                        result.success(bound)
                    }
                    "updateNativeVoiceEndpoint" -> {
                        val targetIp = call.argument<String>("targetIp")
                        val targetPort = call.argument<Int>("targetPort")
                            ?: NativeVoiceUdpEngine.VOICE_PORT
                        nativeVoiceEngine.updateEndpoint(targetIp, targetPort)
                        result.success(true)
                    }
                    "setNativeVoiceMuted" -> {
                        val muted = call.argument<Boolean>("muted") ?: false
                        nativeVoiceEngine.setMuted(muted)
                        result.success(true)
                    }
                    "setNativeVoiceSpeaker" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        speakerRoutingEnabled = enabled
                        nativeVoiceEngine.setSpeaker(enabled)
                        result.success(true)
                    }
                    "setNativeVoicePaused" -> {
                        val paused = call.argument<Boolean>("paused") ?: false
                        nativeVoiceEngine.setPaused(paused)
                        result.success(true)
                    }
                    "getNativeVoiceStats" -> {
                        result.success(nativeVoiceEngine.getStats())
                    }
                    "stopNativeVoiceUdp" -> {
                        nativeVoiceEngine.stop()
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
                    "startSosAlarm" -> {
                        startSosAlarm()
                        result.success(true)
                    }
                    "stopSosAlarm" -> {
                        stopSosAlarm()
                        result.success(true)
                    }
                    "startRescueWhistle" -> {
                        startRescueWhistle()
                        result.success(true)
                    }
                    "stopRescueWhistle" -> {
                        stopRescueWhistle()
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

        // Switch HAL to MODE_IN_COMMUNICATION BEFORE creating AudioRecord so hardware AEC/NS engage cleanly.
        configureAudioRoute(speakerRoutingEnabled)

        val frameBytes = 640 // 20ms @ 16kHz 16-bit mono (50 pkt/s)
        val minBuf = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(frameBytes * 3)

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
                val port = record["p"]?.toIntOrNull() ?: 45455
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

    @SuppressLint("MissingPermission")
    private fun triggerWifiDirectDiscoveryPulse(durationMs: Long): Boolean {
        if (!hasWifiDiscoveryPermissions()) return false
        initWifiP2p()
        val manager = wifiP2pManager ?: return false
        val channel = p2pChannel ?: return false
        mainHandler.removeCallbacks(discoveryPulseStopRunnable)
        var ok = false
        runCatching {
            manager.discoverPeers(channel, object : WifiP2pManager.ActionListener {
                override fun onSuccess() = Unit
                override fun onFailure(reason: Int) = Unit
            })
            ok = true
        }
        if (ok) {
            mainHandler.postDelayed(discoveryPulseStopRunnable, durationMs)
        }
        return ok
    }

    @SuppressLint("MissingPermission")
    private fun releaseWifiDirectTransferSession() {
        mainHandler.removeCallbacks(discoveryPulseStopRunnable)
        runCatching { hotspotReservation?.close() }
        hotspotReservation = null
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        runCatching { manager.stopPeerDiscovery(channel, null) }
        runCatching { manager.cancelConnect(channel, null) }
        runCatching { manager.removeGroup(channel, null) }
    }

    private fun isDeviceScreenInteractive(): Boolean {
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return true
        return pm.isInteractive
    }

    private fun registerScreenStateReceiver() {
        if (screenReceiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
        }
        runCatching {
            ContextCompat.registerReceiver(
                this,
                screenStateReceiver,
                filter,
                ContextCompat.RECEIVER_NOT_EXPORTED
            )
            screenReceiverRegistered = true
        }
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
    private fun registerBleWakeupFilter(): Boolean {
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter ?: return false
        if (!adapter.isEnabled) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        val scanner = adapter.bluetoothLeScanner ?: return false
        val pi = BleWakeupReceiver.buildPendingIntent(applicationContext)
        bleWakeupPendingIntent = pi
        val filters = BleWakeupReceiver.buildHardwareOffloadFilters()
        val settings = BleWakeupReceiver.buildLowPowerSettings()
        return runCatching {
            runCatching { scanner.stopScan(pi) }
            scanner.startScan(filters, settings, pi)
            bleWakeupFilterRegistered = true
            true
        }.getOrDefault(false)
    }

    @SuppressLint("MissingPermission")
    private fun unregisterBleWakeupFilter() {
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val scanner = bm?.adapter?.bluetoothLeScanner
        val pi = bleWakeupPendingIntent ?: BleWakeupReceiver.buildPendingIntent(applicationContext)
        runCatching { scanner?.stopScan(pi) }
        bleWakeupFilterRegistered = false
    }

    @SuppressLint("MissingPermission")
    private fun emitBleWakeupPulse(username: String, flag: Int, durationMs: Long): Boolean {
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = bm?.adapter ?: return false
        if (!adapter.isEnabled) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_ADVERTISE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        val advertiser = adapter.bluetoothLeAdvertiser ?: return false
        stopBleWakeupPulse()

        val cleanTag = username.trim().lowercase().replace(Regex("[^a-z0-9_-]"), "").take(8)
        val tagBytes = cleanTag.toByteArray(Charsets.UTF_8)
        val payload = ByteArray(2 + tagBytes.size)
        payload[0] = BleWakeupReceiver.MAGIC_BYTE
        payload[1] = flag.coerceIn(1, 4).toByte()
        if (tagBytes.isNotEmpty()) {
            System.arraycopy(tagBytes, 0, payload, 2, tagBytes.size)
        }

        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(
                if (flag >= BleWakeupReceiver.FLAG_CALL) {
                    AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY
                } else {
                    AdvertiseSettings.ADVERTISE_MODE_BALANCED
                }
            )
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .setConnectable(true)
            .setTimeout(durationMs.toInt().coerceIn(1500, 12000))
            .build()

        val data = AdvertiseData.Builder()
            .setIncludeDeviceName(false)
            .addServiceUuid(ParcelUuid(BleWakeupReceiver.SERVICE_UUID))
            .addManufacturerData(BleWakeupReceiver.MESH_COMPANY_ID, payload)
            .build()

        val cb = object : AdvertiseCallback() {}
        wakeupAdvCallback = cb
        return runCatching {
            advertiser.startAdvertising(settings, data, cb)
            mainHandler.postDelayed(wakeupAdvStopRunnable, durationMs.coerceIn(1500L, 12000L))
            true
        }.getOrDefault(false)
    }

    @SuppressLint("MissingPermission")
    private fun stopBleWakeupPulse() {
        mainHandler.removeCallbacks(wakeupAdvStopRunnable)
        val cb = wakeupAdvCallback ?: return
        wakeupAdvCallback = null
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        runCatching { bm?.adapter?.bluetoothLeAdvertiser?.stopAdvertising(cb) }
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
                        val peerPort = parts.getOrNull(1)?.toIntOrNull() ?: 45455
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
        val peerPort = parts.getOrNull(1)?.toIntOrNull() ?: 45455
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
    private fun startSosAlarm() {
        stopRingAndDialTones()
        stopSosAlarm()
        sosAlarmRunning.set(true)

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
                        .setUsage(AudioAttributes.USAGE_ALARM)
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
        }.getOrNull()

        if (track != null && track.state == AudioTrack.STATE_INITIALIZED) {
            sosAlarmTrack = track
            track.play()
            sosAlarmThread = Thread {
                val chunkSamples = 320
                val pcm = ShortArray(chunkSamples)
                var sampleIdx = 0L
                val cycleSamples = sr * 2
                val activeSamples = (sr * 1.4).toInt()
                while (sosAlarmRunning.get()) {
                    for (i in 0 until chunkSamples) {
                        val pos = (sampleIdx % cycleSamples).toInt()
                        val sampleVal = if (pos < activeSamples) {
                            val t = sampleIdx.toDouble() / sr
                            // Emergency distress klaxon sweeping 880 Hz <-> 1380 Hz
                            val sweep = ((pos % (sr / 4)).toDouble() / (sr / 4))
                            val freq = 880.0 + sweep * 500.0
                            val wave = sin(2.0 * PI * freq * t)
                            (wave * 24000).toInt().coerceIn(-32767, 32767)
                        } else {
                            0
                        }
                        pcm[i] = sampleVal.toShort()
                        sampleIdx++
                    }
                    if (!sosAlarmRunning.get()) break
                    runCatching { track.write(pcm, 0, pcm.size) }
                }
            }.apply {
                isDaemon = true
                name = "MeshChatSosAlarmThread"
                start()
            }
        } else {
            runCatching { track?.release() }
        }

        runCatching {
            val vib = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
            sosVibrator = vib
            // SOS Morse (... --- ...) repeating vibration pattern
            val sosPattern = longArrayOf(
                0,
                160, 110, 160, 110, 160, 240,
                420, 110, 420, 110, 420, 240,
                160, 110, 160, 110, 160, 750
            )
            vib?.vibrate(VibrationEffect.createWaveform(sosPattern, 0))
        }
    }

    private fun stopSosAlarm() {
        sosAlarmRunning.set(false)
        runCatching { sosVibrator?.cancel() }
        sosVibrator = null
        runCatching { sosAlarmThread?.join(250) }
        sosAlarmThread = null
        runCatching {
            sosAlarmTrack?.pause()
            sosAlarmTrack?.flush()
            sosAlarmTrack?.stop()
            sosAlarmTrack?.release()
        }
        sosAlarmTrack = null
    }

    private fun setTorchEnabled(enabled: Boolean): Boolean {
        return runCatching {
            val cm = getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return false
            var targetId = torchCameraId
            if (targetId == null) {
                for (id in cm.cameraIdList) {
                    val chars = cm.getCameraCharacteristics(id)
                    val hasFlash = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                    val lens = chars.get(CameraCharacteristics.LENS_FACING)
                    if (hasFlash) {
                        targetId = id
                        if (lens == CameraCharacteristics.LENS_FACING_BACK) {
                            break
                        }
                    }
                }
                torchCameraId = targetId
            }
            val camId = targetId ?: return false
            cm.setTorchMode(camId, enabled)
            torchActive = enabled
            true
        }.getOrElse { false }
    }

    private fun startRescueWhistle() {
        stopRescueWhistle()
        stopSosAlarm()
        stopRingAndDialTones()
        rescueWhistleRunning.set(true)

        val sampleRate = 16000
        val minBuf = AudioTrack.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(3200)

        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(minBuf)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()

        runCatching { track.setVolume(AudioTrack.getMaxVolume()) }
        rescueWhistleTrack = track
        runCatching { track.play() }

        rescueWhistleThread = Thread {
            val chunkSamples = 320
            val pcm = ShortArray(chunkSamples)
            var sampleIdx = 0L
            while (rescueWhistleRunning.get()) {
                val cyclePos = (sampleIdx % 27200L).toInt()
                val active = cyclePos < 20800
                for (i in 0 until chunkSamples) {
                    pcm[i] = if (active) {
                        val t = (sampleIdx + i) / sampleRate.toDouble()
                        val mod = ((cyclePos + i) % 1600) < 800
                        val freq = if (mod) 3180.0 else 3420.0
                        val wave = sin(2.0 * PI * freq * t)
                        (wave * 31000.0).toInt().coerceIn(-32767, 32767).toShort()
                    } else {
                        0
                    }
                }
                sampleIdx += chunkSamples
                val written = runCatching {
                    track.write(pcm, 0, pcm.size)
                }.getOrDefault(-1)
                if (written < 0) break
            }
        }.apply {
            isDaemon = true
            name = "MeshChatWhistleThread"
            start()
        }
    }

    private fun stopRescueWhistle() {
        rescueWhistleRunning.set(false)
        runCatching { rescueWhistleThread?.join(250) }
        rescueWhistleThread = null
        runCatching {
            rescueWhistleTrack?.pause()
            rescueWhistleTrack?.flush()
            rescueWhistleTrack?.stop()
            rescueWhistleTrack?.release()
        }
        rescueWhistleTrack = null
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
        val tempTenths = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0
        val temperatureC = if (tempTenths > 0) tempTenths / 10.0 else 0.0
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val thermalStatus = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            runCatching { pm.currentThermalStatus }.getOrDefault(0)
        } else {
            0
        }
        val isThermalHot = temperatureC >= 41.0 || thermalStatus >= PowerManager.THERMAL_STATUS_MODERATE
        return mapOf(
            "batteryPercent" to percent,
            "isCharging" to isCharging,
            "isPowerSaveMode" to pm.isPowerSaveMode,
            "isIgnoringOptimizations" to pm.isIgnoringBatteryOptimizations(packageName),
            "temperatureC" to temperatureC,
            "thermalStatus" to thermalStatus,
            "isThermalHot" to isThermalHot
        )
    }

    @Suppress("DEPRECATION")
    private fun wakeScreenForAlert(durationMs: Long = 3500L): Boolean {
        return runCatching {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            if (!pm.isInteractive) {
                runCatching {
                    if (alertWakeLock?.isHeld == true) alertWakeLock?.release()
                }
                val wl = pm.newWakeLock(
                    PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
                    "MeshChat:UrgentAlertWake"
                )
                wl.setReferenceCounted(false)
                wl.acquire(durationMs)
                alertWakeLock = wl
            }
            true
        }.getOrDefault(false)
    }

    private fun emitGsmCallState(inGsmCall: Boolean) {
        mainHandler.post {
            eventSink?.success(
                mapOf(
                    "event" to "gsmCallState",
                    "inGsmCall" to inGsmCall
                )
            )
        }
    }

    private fun registerGsmCallMonitor() {
        if (gsmCallMonitorRegistered) return
        gsmCallMonitorRegistered = true
        val tm = getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager ?: return
        runCatching {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val cb = object : TelephonyCallback(), TelephonyCallback.CallStateListener {
                    override fun onCallStateChanged(state: Int) {
                        emitGsmCallState(state != TelephonyManager.CALL_STATE_IDLE)
                    }
                }
                tm.registerTelephonyCallback(mainExecutor, cb)
                telephonyCallback = cb
            } else {
                @Suppress("DEPRECATION")
                val listener = object : PhoneStateListener() {
                    @Deprecated("Deprecated in Java")
                    override fun onCallStateChanged(state: Int, phoneNumber: String?) {
                        emitGsmCallState(state != TelephonyManager.CALL_STATE_IDLE)
                    }
                }
                @Suppress("DEPRECATION")
                tm.listen(listener, PhoneStateListener.LISTEN_CALL_STATE)
                legacyPhoneListener = listener
            }
        }
    }

    private fun unregisterGsmCallMonitor() {
        if (!gsmCallMonitorRegistered) return
        gsmCallMonitorRegistered = false
        val tm = getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager ?: return
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (telephonyCallback as? TelephonyCallback)?.let {
                    tm.unregisterTelephonyCallback(it)
                }
                telephonyCallback = null
            } else {
                @Suppress("DEPRECATION")
                legacyPhoneListener?.let {
                    tm.listen(it, PhoneStateListener.LISTEN_NONE)
                }
                legacyPhoneListener = null
            }
        }
    }

    private fun hasBluetoothPermissions(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) ==
                PackageManager.PERMISSION_GRANTED &&
                ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun hasWifiDiscoveryPermissions(): Boolean {
        val fineLoc = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        val nearbyWifi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.NEARBY_WIFI_DEVICES) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            false
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            nearbyWifi || fineLoc
        } else {
            fineLoc
        }
    }

    private fun hasLocationPermission(): Boolean {
        return ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun hasNotificationPermission(): Boolean {
        val runtimeOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        val enabledInSettings = runCatching {
            NotificationManagerCompat.from(this).areNotificationsEnabled()
        }.getOrDefault(true)
        return runtimeOk && enabledInSettings
    }

    private fun collectHealthDiagnostics(): Map<String, Any> {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val btAdapter = bm?.adapter
        return mapOf(
            "bluetoothSupported" to (btAdapter != null),
            "bluetoothEnabled" to (btAdapter?.isEnabled == true),
            "bluetoothPermOk" to hasBluetoothPermissions(),
            "wifiEnabled" to isWifiServiceEnabled(),
            "wifiPermOk" to hasWifiDiscoveryPermissions(),
            "locationEnabled" to isLocationServiceEnabled(),
            "locationPermOk" to hasLocationPermission(),
            "notificationPermOk" to hasNotificationPermission(),
            "isIgnoringBatteryOptimizations" to pm.isIgnoringBatteryOptimizations(packageName),
            "foregroundServiceActive" to MeshBackgroundService.isRunning
        )
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            pendingNotificationResult?.success(hasNotificationPermission())
            pendingNotificationResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_NOTIFICATION_PERM
            )
            return
        }
        if (!hasNotificationPermission()) {
            runCatching {
                val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(intent)
            }
        }
        result.success(hasNotificationPermission())
    }

    private fun getOfflineInstallerInfo(): Map<String, Any> {
        return try {
            val sourceApk = File(applicationInfo.sourceDir)
            if (!sourceApk.exists() || !sourceApk.isFile) {
                return mapOf("ok" to false, "error" to "Installed APK path not accessible.")
            }
            val pkgInfo = runCatching { packageManager.getPackageInfo(packageName, 0) }.getOrNull()
            val ver = pkgInfo?.versionName?.replace(Regex("[^a-zA-Z0-9._-]"), "_") ?: "offline"
            var readableFile = sourceApk
            if (!sourceApk.canRead()) {
                val shareDir = File(cacheDir, "share").apply { mkdirs() }
                val destApk = File(shareDir, "MeshChat-$ver.apk")
                if (!destApk.exists() || destApk.length() != sourceApk.length()) {
                    sourceApk.inputStream().use { input ->
                        destApk.outputStream().use { output ->
                            input.copyTo(output, 32 * 1024)
                        }
                    }
                }
                readableFile = destApk
            }
            mapOf(
                "ok" to true,
                "sourcePath" to readableFile.absolutePath,
                "fileName" to "MeshChat.apk",
                "versionName" to (pkgInfo?.versionName ?: "1.0.0"),
                "sizeBytes" to readableFile.length()
            )
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: "Failed to locate APK"))
        }
    }

    private fun openWifiHotspotSettings(): Boolean {
        val candidates = listOf(
            Intent("android.settings.TETHER_SETTINGS"),
            Intent(Settings.ACTION_WIRELESS_SETTINGS),
            Intent(Settings.ACTION_WIFI_SETTINGS)
        )
        for (intent in candidates) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val resolved = runCatching { intent.resolveActivity(packageManager) != null }.getOrDefault(false)
            if (resolved) {
                val launched = runCatching {
                    startActivity(intent)
                    true
                }.getOrDefault(false)
                if (launched) return true
            }
        }
        return false
    }

    @SuppressLint("MissingPermission")
    private fun startLocalOnlyHotspotForShare(result: MethodChannel.Result) {
        val existing = hotspotReservation
        if (existing != null) {
            val ssid = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                existing.softApConfiguration?.ssid.orEmpty()
            } else {
                @Suppress("DEPRECATION")
                existing.wifiConfiguration?.SSID.orEmpty()
            }
            val pwd = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                existing.softApConfiguration?.passphrase.orEmpty()
            } else {
                @Suppress("DEPRECATION")
                existing.wifiConfiguration?.preSharedKey.orEmpty()
            }
            if (ssid.isNotBlank()) {
                result.success(
                    mapOf(
                        "started" to true,
                        "ssid" to ssid,
                        "passphrase" to pwd,
                        "ip" to "192.168.43.1"
                    )
                )
                return
            }
        }
        startLocalOnlyHotspotFallback(result)
    }

    private fun shareOfflineApk(preferBluetooth: Boolean = false): Map<String, Any> {
        return try {
            val sourceApk = File(applicationInfo.sourceDir)
            if (!sourceApk.exists() || !sourceApk.isFile) {
                return mapOf("ok" to false, "error" to "Installed APK path not accessible.")
            }
            val pkgInfo = runCatching { packageManager.getPackageInfo(packageName, 0) }.getOrNull()
            val ver = pkgInfo?.versionName?.replace(Regex("[^a-zA-Z0-9._-]"), "_") ?: "offline"
            val shareDir = File(cacheDir, "share").apply { mkdirs() }
            val destApk = File(shareDir, "MeshChat-$ver.apk")
            if (!destApk.exists() || destApk.length() != sourceApk.length()) {
                sourceApk.inputStream().use { input ->
                    destApk.outputStream().use { output ->
                        input.copyTo(output, 32 * 1024)
                    }
                }
            }
            val uri = FileProvider.getUriForFile(
                this,
                "${packageName}.fileprovider",
                destApk
            )
            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                type = "application/vnd.android.package-archive"
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, "MeshChat Offline Installer (APK)")
                putExtra(
                    Intent.EXTRA_TEXT,
                    "Install MeshChat for offline Wi-Fi Direct, Bluetooth Mesh & Emergency SOS chat without internet."
                )
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }

            if (preferBluetooth) {
                val resolvedHandlers = packageManager.queryIntentActivities(sendIntent, 0)
                val btMatch = resolvedHandlers.firstOrNull { info ->
                    val pkg = info.activityInfo.packageName.lowercase()
                    val cls = info.activityInfo.name.lowercase()
                    pkg.contains("bluetooth") || cls.contains("bluetooth") || cls.contains("opp")
                }
                if (btMatch != null) {
                    val btIntent = Intent(sendIntent).apply {
                        setClassName(btMatch.activityInfo.packageName, btMatch.activityInfo.name)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    mainHandler.post {
                        runCatching { startActivity(btIntent) }.onFailure {
                            val fallback = Intent.createChooser(sendIntent, "Send MeshChat APK via Bluetooth").apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            runCatching { startActivity(fallback) }
                        }
                    }
                    return mapOf(
                        "ok" to true,
                        "path" to destApk.absolutePath,
                        "sizeBytes" to destApk.length(),
                        "mode" to "android_bluetooth_direct"
                    )
                }
            }

            val chooserTitle = if (preferBluetooth) {
                "Send MeshChat APK via Bluetooth"
            } else {
                "Share MeshChat Offline (APK)"
            }
            val chooser = Intent.createChooser(sendIntent, chooserTitle).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            mainHandler.post {
                runCatching { startActivity(chooser) }
            }
            mapOf(
                "ok" to true,
                "path" to destApk.absolutePath,
                "sizeBytes" to destApk.length(),
                "mode" to (if (preferBluetooth) "android_bluetooth_chooser" else "android_share_sheet")
            )
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: "Failed to prepare APK share"))
        }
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
        // Target ~80ms (4 x 20ms = 2560B) low-latency hardware buffer while honoring HAL minimum.
        val bufSize = minBuf.coerceAtLeast(2560)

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
                var item = runCatching {
                    playQueue.poll(20, TimeUnit.MILLISECONDS)
                }.getOrNull() ?: continue

                // Drop frames older than 250ms and keep queue trimmed near ~80ms (<= 4 frames).
                var nowElapsed = SystemClock.elapsedRealtime()
                while (nowElapsed - item.enqueuedElapsedMs > 250L || playQueue.size > 4) {
                    val newer = playQueue.poll() ?: break
                    item = newer
                    nowElapsed = SystemClock.elapsedRealtime()
                }
                if (nowElapsed - item.enqueuedElapsedMs > 250L) {
                    continue
                }
                runCatching {
                    track.write(item.data, 0, item.data.size, AudioTrack.WRITE_BLOCKING)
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
                .setOnAudioFocusChangeListener({ focusChange ->
                    when (focusChange) {
                        AudioManager.AUDIOFOCUS_LOSS,
                        AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                            emitGsmCallState(true)
                        }
                        AudioManager.AUDIOFOCUS_GAIN -> {
                            emitGsmCallState(false)
                        }
                    }
                }, mainHandler)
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
    private fun getWifiConnectionStatus(): Map<String, Any> {
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val wifiEnabled = wm?.isWifiEnabled == true
        var hasWifiTransport = false
        var hasInternet = false
        if (cm != null) {
            val activeNet = cm.activeNetwork
            val activeCaps = if (activeNet != null) cm.getNetworkCapabilities(activeNet) else null
            if (activeCaps != null) {
                hasWifiTransport = activeCaps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                hasInternet = activeCaps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            }
            if (!hasWifiTransport) {
                @Suppress("DEPRECATION")
                for (net in cm.allNetworks) {
                    val caps = cm.getNetworkCapabilities(net) ?: continue
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                        hasWifiTransport = true
                        if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                            hasInternet = true
                        }
                        break
                    }
                }
            }
        }
        val info = runCatching { wm?.connectionInfo }.getOrNull()
        val rawSsid = info?.ssid?.trim('"').orEmpty()
        val cleanSsid = if (rawSsid.equals("<unknown ssid>", ignoreCase = true)) "" else rawSsid
        val hasWifiAssociation = hasWifiTransport ||
            (wifiEnabled && info != null && (info.networkId != -1 || info.ipAddress != 0))
        val isMeshHotspotOrDirect = cleanSsid.startsWith("MeshChat-Node") ||
            cleanSsid.startsWith("DIRECT-")
        val hasRegularWifi = hasWifiAssociation && !isMeshHotspotOrDirect
        return mapOf(
            "wifiEnabled" to wifiEnabled,
            "hasRegularWifi" to hasRegularWifi,
            "hasAnyWifiConnection" to hasWifiAssociation,
            "hasInternet" to hasInternet,
            "ssid" to cleanSsid
        )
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

    private fun saveMediaToPublicStorage(
        sourcePath: String,
        kind: String,
        rawFileName: String
    ): Map<String, Any> {
        if (sourcePath.isBlank()) {
            return mapOf("ok" to false, "error" to "Missing source path")
        }
        val srcFile = File(sourcePath)
        if (!srcFile.exists() || !srcFile.isFile) {
            return mapOf("ok" to false, "error" to "Source file not found")
        }

        val safeName = rawFileName.ifBlank { srcFile.name }.replace(Regex("[/\\\\:*?\"<>|]"), "_")
        val ext = safeName.substringAfterLast('.', "").lowercase()
        val mimeType = when (kind.lowercase()) {
            "image" -> if (ext == "png") "image/png" else if (ext == "webp") "image/webp" else "image/jpeg"
            "video" -> if (ext == "webm") "video/webm" else "video/mp4"
            "audio" -> if (ext == "mp3") "audio/mpeg" else if (ext == "m4a") "audio/mp4" else "audio/wav"
            else -> when (ext) {
                "pdf" -> "application/pdf"
                "txt" -> "text/plain"
                "zip" -> "application/zip"
                "apk" -> "application/vnd.android.package-archive"
                "jpg", "jpeg" -> "image/jpeg"
                "png" -> "image/png"
                "mp4" -> "video/mp4"
                "wav" -> "audio/wav"
                else -> "application/octet-stream"
            }
        }

        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val (collectionUri, relDir, folderLabel) = when (kind.lowercase()) {
                    "image" -> Triple(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        "${Environment.DIRECTORY_PICTURES}/MeshChat",
                        "Pictures/MeshChat"
                    )
                    "video" -> Triple(
                        MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                        "${Environment.DIRECTORY_MOVIES}/MeshChat",
                        "Movies/MeshChat"
                    )
                    else -> Triple(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                        "${Environment.DIRECTORY_DOWNLOADS}/MeshChat",
                        "Downloads/MeshChat"
                    )
                }

                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relDir)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }

                val resolver = applicationContext.contentResolver
                val uri = resolver.insert(collectionUri, values)
                    ?: return mapOf("ok" to false, "error" to "MediaStore insert failed")

                try {
                    resolver.openOutputStream(uri)?.use { out ->
                        FileInputStream(srcFile).use { input ->
                            input.copyTo(out, 16 * 1024)
                        }
                    } ?: throw IllegalStateException("Unable to open output stream")

                    val doneValues = ContentValues().apply {
                        put(MediaStore.MediaColumns.IS_PENDING, 0)
                    }
                    resolver.update(uri, doneValues, null, null)
                } catch (e: Throwable) {
                    runCatching { resolver.delete(uri, null, null) }
                    throw e
                }

                mapOf(
                    "ok" to true,
                    "uri" to uri.toString(),
                    "displayPath" to "$folderLabel/$safeName",
                    "mimeType" to mimeType
                )
            } else {
                val subDir = when (kind.lowercase()) {
                    "image" -> Environment.DIRECTORY_PICTURES
                    "video" -> Environment.DIRECTORY_MOVIES
                    else -> Environment.DIRECTORY_DOWNLOADS
                }
                @Suppress("DEPRECATION")
                val baseDir = Environment.getExternalStoragePublicDirectory(subDir)
                val targetDir = File(baseDir, "MeshChat").apply { mkdirs() }
                var dest = File(targetDir, safeName)
                if (dest.exists()) {
                    val stem = safeName.substringBeforeLast('.')
                    val suffix = if (safeName.contains('.')) ".${safeName.substringAfterLast('.')}" else ""
                    dest = File(targetDir, "${stem}_${System.currentTimeMillis()}$suffix")
                }
                srcFile.copyTo(dest, overwrite = true)
                MediaScannerConnection.scanFile(
                    applicationContext,
                    arrayOf(dest.absolutePath),
                    arrayOf(mimeType),
                    null
                )
                mapOf(
                    "ok" to true,
                    "uri" to dest.absolutePath,
                    "displayPath" to dest.absolutePath,
                    "mimeType" to mimeType
                )
            }
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: "Save failed"))
        }
    }

    private fun openSavedFile(path: String, mimeType: String): Boolean {
        return runCatching {
            val intent = if (path.startsWith("content://")) {
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(Uri.parse(path), mimeType.ifBlank { "*/*" })
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            } else {
                Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            }
            startActivity(intent)
            true
        }.getOrElse {
            runCatching {
                startActivity(
                    Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                true
            }.getOrDefault(false)
        }
    }

    private fun isValidGpsLocation(loc: Location?): Boolean {
        if (loc == null) return false
        val lat = loc.latitude
        val lng = loc.longitude
        if (!lat.isFinite() || !lng.isFinite()) return false
        if (kotlin.math.abs(lat) > 90.0 || kotlin.math.abs(lng) > 180.0) return false
        return kotlin.math.abs(lat) >= 0.0001 || kotlin.math.abs(lng) >= 0.0001
    }

    private fun isHighPrecisionGpsLocation(loc: Location?): Boolean {
        if (!isValidGpsLocation(loc) || loc == null) return false
        if (!loc.hasAccuracy()) return false
        val acc = loc.accuracy
        if (!acc.isFinite() || acc <= 0f || acc > 15f) return false
        if (loc.hasSpeed()) {
            val spd = loc.speed
            if (!spd.isFinite() || spd > 40f) return false
        }
        val prev = lastCachedGpsLocation
        if (prev != null && isValidGpsLocation(prev)) {
            val dtMs = loc.time - prev.time
            if (dtMs in 250L..120_000L) {
                val distMeters = prev.distanceTo(loc)
                val computedSpeed = distMeters / (dtMs / 1000.0)
                if (computedSpeed > 40.0) return false
            }
        }
        return true
    }

    @SuppressLint("MissingPermission")
    private fun fetchCurrentGpsLocation(result: MethodChannel.Result) {
        val hasFine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasFine) {
            result.success(null)
            return
        }

        val replied = AtomicBoolean(false)
        fun complete(loc: Location?) {
            val validLoc = if (isHighPrecisionGpsLocation(loc)) loc else null
            if (replied.compareAndSet(false, true)) {
                mainHandler.post {
                    if (validLoc == null) {
                        result.success(null)
                    } else {
                        result.success(locationToMap(validLoc))
                    }
                }
            }
        }

        fun tryLocationManager(): Location? {
            val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return null
            val gps = runCatching { lm.getLastKnownLocation(LocationManager.GPS_PROVIDER) }.getOrNull()
                ?.takeIf { isHighPrecisionGpsLocation(it) }
            return gps
        }

        val fused = LocationServices.getFusedLocationProviderClient(this)
        val cts = CancellationTokenSource()

        mainHandler.postDelayed({
            if (!replied.get()) {
                cts.cancel()
                complete(tryLocationManager())
            }
        }, 5500)

        runCatching {
            fused.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, cts.token)
                .addOnSuccessListener { loc ->
                    if (isHighPrecisionGpsLocation(loc)) {
                        complete(loc)
                    } else {
                        fused.lastLocation
                            .addOnSuccessListener { last ->
                                if (isHighPrecisionGpsLocation(last)) {
                                    complete(last)
                                } else {
                                    requestSingleShotLocationManager { lmLoc ->
                                        complete(lmLoc?.takeIf { isHighPrecisionGpsLocation(it) } ?: tryLocationManager())
                                    }
                                }
                            }
                            .addOnFailureListener {
                                complete(tryLocationManager())
                            }
                    }
                }
                .addOnFailureListener {
                    complete(tryLocationManager())
                }
        }.onFailure {
            complete(tryLocationManager())
        }
    }

    private fun locationToMap(loc: Location, isCached: Boolean = false): Map<String, Any> {
        if (!isCached) {
            lastCachedGpsLocation = loc
        }
        return mapOf(
            "lat" to loc.latitude,
            "lng" to loc.longitude,
            "accuracy" to loc.accuracy.toDouble(),
            "altitude" to if (loc.hasAltitude()) loc.altitude else 0.0,
            "speed" to if (loc.hasSpeed() && loc.speed.isFinite()) loc.speed.toDouble() else 0.0,
            "satellites" to gnssUsedCount,
            "visibleSatellites" to gnssVisibleCount,
            "provider" to (loc.provider ?: "gps"),
            "timestampMs" to loc.time,
            "cached" to isCached
        )
    }

    @SuppressLint("MissingPermission")
    private fun startGpsPolling(): Boolean {
        val hasFine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasFine) {
            return false
        }
        if (gpsPollingActive.get()) {
            return true
        }
        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
        gpsLocationManager = lm

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            runCatching {
                val cb = object : GnssStatus.Callback() {
                    override fun onSatelliteStatusChanged(status: GnssStatus) {
                        var used = 0
                        val total = status.satelliteCount
                        for (i in 0 until total) {
                            if (status.usedInFix(i)) used++
                        }
                        gnssUsedCount = used
                        gnssVisibleCount = total
                    }
                }
                gnssStatusCallback = cb
                lm.registerGnssStatusCallback(cb, mainHandler)
            }
        }

        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (!isHighPrecisionGpsLocation(location)) {
                    val prev = lastCachedGpsLocation
                    val nowMs = SystemClock.elapsedRealtime()
                    if (prev != null && isValidGpsLocation(prev) && nowMs - lastCachedGpsEmitMs >= 3000L) {
                        lastCachedGpsEmitMs = nowMs
                        val cachedPayload = locationToMap(prev, isCached = true)
                        mainHandler.post {
                            gpsEventSink?.success(cachedPayload)
                        }
                    }
                    return
                }
                val payload = locationToMap(location, isCached = false)
                mainHandler.post {
                    gpsEventSink?.success(payload)
                }
            }

            @Deprecated("Deprecated in Android API")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
            override fun onProviderEnabled(provider: String) = Unit
            override fun onProviderDisabled(provider: String) = Unit
        }
        gpsLocationListener = listener

        var startedAny = false
        if (runCatching { lm.isProviderEnabled(LocationManager.GPS_PROVIDER) }.getOrDefault(false)) {
            runCatching {
                lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1200L, 0f, listener, mainHandler.looper)
                startedAny = true
            }
        }

        gpsPollingActive.set(startedAny)
        val gpsLast = runCatching { lm.getLastKnownLocation(LocationManager.GPS_PROVIDER) }.getOrNull()
            ?.takeIf { isHighPrecisionGpsLocation(it) }
        if (gpsLast != null) {
            val payload = locationToMap(gpsLast)
            mainHandler.post {
                gpsEventSink?.success(payload)
            }
        }
        return startedAny
    }

    private fun stopGpsPolling() {
        gpsPollingActive.set(false)
        val lm = gpsLocationManager ?: (getSystemService(Context.LOCATION_SERVICE) as? LocationManager)
        gpsLocationListener?.let { l -> runCatching { lm?.removeUpdates(l) } }
        gpsNetworkListener?.let { l -> runCatching { lm?.removeUpdates(l) } }
        gpsLocationListener = null
        gpsNetworkListener = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            (gnssStatusCallback as? GnssStatus.Callback)?.let { cb ->
                runCatching { lm?.unregisterGnssStatusCallback(cb) }
            }
        }
        gnssStatusCallback = null
        gnssUsedCount = 0
        gnssVisibleCount = 0
    }

    @SuppressLint("MissingPermission")
    private fun requestSingleShotLocationManager(onLocation: (Location?) -> Unit) {
        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (lm == null || !lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
            onLocation(null)
            return
        }
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (!isHighPrecisionGpsLocation(location)) return
                runCatching { lm.removeUpdates(this) }
                onLocation(location)
            }

            @Deprecated("Deprecated in Android API")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
            override fun onProviderEnabled(provider: String) = Unit
            override fun onProviderDisabled(provider: String) = Unit
        }
        runCatching {
            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 0L, 0f, listener, mainHandler.looper)
            mainHandler.postDelayed({
                runCatching { lm.removeUpdates(listener) }
            }, 4500)
        }.onFailure {
            onLocation(null)
        }
    }

    private fun openMapLocation(lat: Double, lng: Double, label: String): Boolean {
        return runCatching {
            val encoded = Uri.encode(label.ifBlank { "Shared Location" })
            val uri = Uri.parse("geo:$lat,$lng?q=$lat,$lng($encoded)")
            val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        }.getOrDefault(false)
    }

    private fun startCompassSensor() {
        stopCompassSensor()
        val sm = getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return
        sensorManager = sm
        val rotVector = sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
        val accel = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val mag = sm.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD)
        var lastEmit = 0L

        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent?) {
                val ev = event ?: return
                val now = System.currentTimeMillis()
                val rotMatrix = FloatArray(9)
                val orientation = FloatArray(3)
                var computed = false

                if (ev.sensor.type == Sensor.TYPE_ROTATION_VECTOR) {
                    SensorManager.getRotationMatrixFromVector(rotMatrix, ev.values)
                    SensorManager.getOrientation(rotMatrix, orientation)
                    computed = true
                } else if (ev.sensor.type == Sensor.TYPE_ACCELEROMETER) {
                    System.arraycopy(ev.values, 0, lastGravity, 0, 3)
                    hasGravity = true
                } else if (ev.sensor.type == Sensor.TYPE_MAGNETIC_FIELD) {
                    System.arraycopy(ev.values, 0, lastGeomagnetic, 0, 3)
                    hasGeomagnetic = true
                }

                if (!computed && hasGravity && hasGeomagnetic) {
                    if (SensorManager.getRotationMatrix(rotMatrix, null, lastGravity, lastGeomagnetic)) {
                        SensorManager.getOrientation(rotMatrix, orientation)
                        computed = true
                    }
                }

                if (computed && now - lastEmit >= 75L) {
                    lastEmit = now
                    val loc = lastCachedGpsLocation
                    val declination = if (loc != null) {
                        GeomagneticField(
                            loc.latitude.toFloat(),
                            loc.longitude.toFloat(),
                            if (loc.hasAltitude()) loc.altitude.toFloat() else 0f,
                            now
                        ).declination.toDouble()
                    } else {
                        0.0
                    }
                    val deg = ((Math.toDegrees(orientation[0].toDouble()) + declination + 360.0) % 360.0)
                    mainHandler.post {
                        compassEventSink?.success(deg)
                    }
                }
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
        }
        compassListener = listener
        if (rotVector != null) {
            sm.registerListener(listener, rotVector, SensorManager.SENSOR_DELAY_UI)
        } else {
            accel?.let { sm.registerListener(listener, it, SensorManager.SENSOR_DELAY_UI) }
            mag?.let { sm.registerListener(listener, it, SensorManager.SENSOR_DELAY_UI) }
        }
    }

    private fun stopCompassSensor() {
        compassListener?.let { listener ->
            runCatching { sensorManager?.unregisterListener(listener) }
        }
        compassListener = null
    }

    @SuppressLint("MissingPermission")
    private fun startVideoCamera(
        front: Boolean,
        targetWidth: Int,
        targetHeight: Int,
        jpegQuality: Int
    ): Boolean {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        stopVideoCamera()
        cameraLensFront = front
        cameraTargetWidth = targetWidth.coerceIn(160, 640)
        cameraTargetHeight = targetHeight.coerceIn(120, 480)
        cameraJpegQuality = jpegQuality.coerceIn(20, 85)

        val cm = getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return false
        val wantedFacing = if (front) {
            CameraCharacteristics.LENS_FACING_FRONT
        } else {
            CameraCharacteristics.LENS_FACING_BACK
        }

        val camId = cm.cameraIdList.firstOrNull { id ->
            val chars = cm.getCameraCharacteristics(id)
            chars.get(CameraCharacteristics.LENS_FACING) == wantedFacing
        } ?: cm.cameraIdList.firstOrNull() ?: return false

        val chars = cm.getCameraCharacteristics(camId)
        cameraSensorOrientation = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
        val streamMap = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val outputSizes = streamMap?.getOutputSizes(ImageFormat.YUV_420_888)
        val chosen = outputSizes
            ?.filter { it.width in 160..640 && it.height in 120..480 }
            ?.minByOrNull {
                kotlin.math.abs(it.width - cameraTargetWidth) + kotlin.math.abs(it.height - cameraTargetHeight)
            }
            ?: outputSizes?.minByOrNull { it.width * it.height }
            ?: android.util.Size(320, 240)

        val thread = HandlerThread("MeshChatCamThread").apply { start() }
        cameraThread = thread
        val handler = Handler(thread.looper)
        cameraHandler = handler

        val reader = ImageReader.newInstance(chosen.width, chosen.height, ImageFormat.YUV_420_888, 2)
        cameraImageReader = reader
        cameraActive.set(true)

        reader.setOnImageAvailableListener({ r ->
            val image = runCatching { r.acquireLatestImage() }.getOrNull() ?: return@setOnImageAvailableListener
            try {
                if (!cameraActive.get()) return@setOnImageAvailableListener
                val now = System.currentTimeMillis()
                if (now - lastCameraFrameMs.get() < 95L) {
                    return@setOnImageAvailableListener
                }
                lastCameraFrameMs.set(now)
                val jpegBytes = yuvImageToRotatedJpeg(
                    image = image,
                    sensorOrientation = cameraSensorOrientation,
                    mirror = cameraLensFront,
                    quality = cameraJpegQuality
                )
                if (jpegBytes != null && jpegBytes.isNotEmpty() && cameraActive.get()) {
                    mainHandler.post {
                        videoCameraSink?.success(jpegBytes)
                    }
                }
            } finally {
                runCatching { image.close() }
            }
        }, handler)

        return runCatching {
            cm.openCamera(camId, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    if (!cameraActive.get()) {
                        device.close()
                        return
                    }
                    cameraDevice = device
                    val surface: Surface = reader.surface
                    val reqBuilder = runCatching {
                        device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                            addTarget(surface)
                            set(
                                CaptureRequest.CONTROL_AF_MODE,
                                CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO
                            )
                        }
                    }.getOrNull() ?: return

                    @Suppress("DEPRECATION")
                    device.createCaptureSession(
                        listOf(surface),
                        object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(session: CameraCaptureSession) {
                                if (!cameraActive.get()) {
                                    session.close()
                                    return
                                }
                                cameraCaptureSession = session
                                runCatching {
                                    session.setRepeatingRequest(reqBuilder.build(), null, handler)
                                }
                            }

                            override fun onConfigureFailed(session: CameraCaptureSession) = Unit
                        },
                        handler
                    )
                }

                override fun onDisconnected(device: CameraDevice) {
                    runCatching { device.close() }
                }

                override fun onError(device: CameraDevice, error: Int) {
                    runCatching { device.close() }
                }
            }, handler)
            true
        }.getOrElse {
            stopVideoCamera()
            false
        }
    }

    private fun stopVideoCamera() {
        cameraActive.set(false)
        runCatching { cameraCaptureSession?.close() }
        cameraCaptureSession = null
        runCatching { cameraDevice?.close() }
        cameraDevice = null
        runCatching { cameraImageReader?.close() }
        cameraImageReader = null
        runCatching { cameraThread?.quitSafely() }
        cameraThread = null
        cameraHandler = null
    }

    private fun yuvImageToRotatedJpeg(
        image: Image,
        sensorOrientation: Int,
        mirror: Boolean,
        quality: Int
    ): ByteArray? {
        val width = image.width
        val height = image.height
        if (width <= 0 || height <= 0 || image.planes.size < 3) return null

        val yPlane = image.planes[0]
        val uPlane = image.planes[1]
        val vPlane = image.planes[2]

        val ySize = width * height
        val nv21 = ByteArray(ySize + ySize / 2)

        val yBuf = yPlane.buffer
        val yRowStride = yPlane.rowStride
        val yPixelStride = yPlane.pixelStride
        var outIdx = 0
        for (row in 0 until height) {
            val rowStart = row * yRowStride
            if (yPixelStride == 1) {
                yBuf.position(rowStart)
                yBuf.get(nv21, outIdx, width)
                outIdx += width
            } else {
                for (col in 0 until width) {
                    nv21[outIdx++] = yBuf.get(rowStart + col * yPixelStride)
                }
            }
        }

        val chromaH = height / 2
        val chromaW = width / 2
        val uBuf = uPlane.buffer
        val vBuf = vPlane.buffer
        val uRowStride = uPlane.rowStride
        val vRowStride = vPlane.rowStride
        val uPixelStride = uPlane.pixelStride
        val vPixelStride = vPlane.pixelStride

        for (row in 0 until chromaH) {
            val uRowStart = row * uRowStride
            val vRowStart = row * vRowStride
            for (col in 0 until chromaW) {
                nv21[outIdx++] = vBuf.get(vRowStart + col * vPixelStride)
                nv21[outIdx++] = uBuf.get(uRowStart + col * uPixelStride)
            }
        }

        val yuv = YuvImage(nv21, ImageFormat.NV21, width, height, null)
        val rawJpegOut = ByteArrayOutputStream()
        if (!yuv.compressToJpeg(Rect(0, 0, width, height), (quality + 12).coerceAtMost(85), rawJpegOut)) {
            return null
        }

        if (sensorOrientation == 0 && !mirror) {
            return rawJpegOut.toByteArray()
        }

        val rawBytes = rawJpegOut.toByteArray()
        val bmp = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size) ?: return rawBytes
        val matrix = Matrix().apply {
            if (sensorOrientation != 0) postRotate(sensorOrientation.toFloat())
            if (mirror) postScale(-1f, 1f)
        }
        val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
        val out = ByteArrayOutputStream()
        rotated.compress(Bitmap.CompressFormat.JPEG, quality, out)
        if (rotated !== bmp) rotated.recycle()
        bmp.recycle()
        return out.toByteArray()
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

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        MeshBackgroundService.autoStartFromLauncher(this)
        if (requestCode == REQ_NOTIFICATION_PERM) {
            val res = pendingNotificationResult
            pendingNotificationResult = null
            res?.success(hasNotificationPermission())
        }
    }

    override fun onDestroy() {
        if (activeActivityRef?.get() === this) {
            activeActivityRef = null
        }
        pendingLocationResult = null
        pendingWifiResult = null
        pendingBluetoothResult = null
        pendingNotificationResult = null
        stopGpsPolling()
        stopCompassSensor()
        stopVideoCamera()
        stopSosAlarm()
        stopRescueWhistle()
        if (torchActive) setTorchEnabled(false)
        stopRingAndDialTones()
        nativeVoiceEngine.stop()
        stopAudioRecord()
        stopAudioTrack()
        removeWifiDirectGroup()
        stopCodedPhyMesh()
        stopBleWakeupPulse()
        stopWifiAware()
        if (multicastLock?.isHeld == true) {
            runCatching { multicastLock?.release() }
        }
        mainHandler.removeCallbacks(discoveryPulseStopRunnable)
        if (screenReceiverRegistered) {
            runCatching { unregisterReceiver(screenStateReceiver) }
            screenReceiverRegistered = false
        }
        unregisterGsmCallMonitor()
        runCatching {
            if (alertWakeLock?.isHeld == true) alertWakeLock?.release()
        }
        alertWakeLock = null
        if (receiverRegistered) {
            runCatching { unregisterReceiver(p2pReceiver) }
        }
        if (!isChangingConfigurations) {
            MeshBackgroundService.isMainActivityAlive = false
            MeshBackgroundService.reclaimFromFlutter(applicationContext)
        }
        super.onDestroy()
    }
}
