package com.example.network

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.net.wifi.WpsInfo
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pManager
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceInfo
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceRequest
import android.os.Build
import android.util.Base64
import android.util.Log
import androidx.core.content.ContextCompat
import com.example.data.local.ChatMessageKind
import com.example.data.local.LocalAccountEntity
import com.example.data.local.MessageDeliveryStatus
import com.example.data.local.MessageEntity
import com.example.data.local.PeerReachability
import com.example.data.media.ImageCompressionHelper
import com.example.data.preferences.AppPreferencesRepository
import com.example.data.preferences.UserMeshSettings
import com.example.data.repository.AuthRepository
import com.example.data.repository.ChatRepository
import com.example.permissions.PermissionHelper
import com.example.security.CryptoManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

data class DiscoveredWifiServicePeer(
    val deviceAddress: String,
    val username: String,
    val displayName: String,
    val keyFingerprint: String,
    val transportLabel: String = "Wi-Fi Direct DNS-SD",
    val tcpPort: Int = WifiDirectMeshManager.MESH_TCP_PORT,
    val lastSeenMs: Long = System.currentTimeMillis()
)

data class MeshNetworkUiState(
    val isMeshRunning: Boolean = false,
    val isWifiP2pEnabled: Boolean = true,
    val isDnsSdAdvertising: Boolean = false,
    val isMdnsActive: Boolean = false,
    val isDiscovering: Boolean = false,
    val dutyCycleSleeping: Boolean = false,
    val isGroupOwner: Boolean = false,
    val localIpAddress: String? = null,
    val directPeersCount: Int = 0,
    val meshOnlyPeersCount: Int = 0,
    val packetsRelayedCount: Int = 0,
    val discoveredPreConnectPeers: List<DiscoveredWifiServicePeer> = emptyList(),
    val activeRoutes: List<MeshRouteEntry> = emptyList(),
    val recentEvents: List<String> = emptyList(),
    val permissionsGranted: Boolean = false,
    val statusBanner: String = "Wi-Fi Mesh Idle"
)

/**
 * Dual-Mode Cross-Platform Wi-Fi Mesh Manager (Zero Bluetooth):
 * 1. Android-to-Android: WifiP2pManager + DNS-SD Pre-Connect Service Discovery.
 * 2. Android-to-PC / SoftAP Hotspot / LAN: NsdManager mDNS (_meshchat._tcp.) + MulticastLock + UDP Subnet Broadcast.
 * 3. Meshtastic-style multi-hop router, encrypted photo frames, and UDP voice call signaling.
 */
class WifiDirectMeshManager(
    context: Context,
    private val authRepository: AuthRepository,
    private val chatRepository: ChatRepository,
    private val preferencesRepository: AppPreferencesRepository,
    private val batteryOptimizationManager: BatteryOptimizationManager,
    private val voiceCallEngine: WifiVoiceCallEngine
) {
    private val appContext = context.applicationContext
    private val wifiP2pManager: WifiP2pManager? by lazy {
        appContext.getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager
    }
    private val nsdManager: NsdManager? by lazy {
        appContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
    }
    private val wifiManager: WifiManager? by lazy {
        appContext.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    }
    private var multicastLock: WifiManager.MulticastLock? = null
    private var p2pChannel: WifiP2pManager.Channel? = null
    private val meshRouter = MeshRouter()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val _networkState = MutableStateFlow(MeshNetworkUiState())
    val networkState: StateFlow<MeshNetworkUiState> = _networkState.asStateFlow()

    private val activeSockets = ConcurrentHashMap<String, SocketSession>()
    private val discoveredServices = ConcurrentHashMap<String, DiscoveredWifiServicePeer>()

    @Volatile
    private var serverSocket: ServerSocket? = null

    @Volatile
    private var udpBeaconSocket: DatagramSocket? = null

    @Volatile
    private var currentAccount: LocalAccountEntity? = null

    @Volatile
    private var currentSettings: UserMeshSettings = UserMeshSettings()

    @Volatile
    private var activeChatPeerId: String? = null

    @Volatile
    private var isAppInForeground: Boolean = true

    private var coordinatorJob: Job? = null
    private var discoveryLoopJob: Job? = null
    private var serverAcceptJob: Job? = null
    private var udpListenJob: Job? = null
    private var receiverRegistered = false
    private var localServiceInfo: WifiP2pDnsSdServiceInfo? = null
    private var serviceRequest: WifiP2pDnsSdServiceRequest? = null
    private var nsdRegistrationListener: NsdManager.RegistrationListener? = null
    private var nsdDiscoveryListener: NsdManager.DiscoveryListener? = null
    private var registeredNsdServiceName: String? = null

    private data class SocketSession(
        val linkId: String,
        val socket: Socket,
        val output: DataOutputStream,
        val remoteIp: String?
    )

    private val p2pReceiver = object : BroadcastReceiver() {
        @SuppressLint("MissingPermission")
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION -> {
                    val state = intent.getIntExtra(
                        WifiP2pManager.EXTRA_WIFI_STATE,
                        WifiP2pManager.WIFI_P2P_STATE_DISABLED
                    )
                    val enabled = state == WifiP2pManager.WIFI_P2P_STATE_ENABLED
                    _networkState.value = _networkState.value.copy(
                        isWifiP2pEnabled = enabled,
                        statusBanner = if (enabled) _networkState.value.statusBanner else "Turn ON Wi-Fi for P2P Mesh"
                    )
                }
                WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION -> {
                    val manager = wifiP2pManager ?: return
                    val channel = p2pChannel ?: return
                    if (!PermissionHelper.hasWifiMeshPermissions(appContext)) return
                    manager.requestConnectionInfo(channel) { info ->
                        if (info != null && info.groupFormed) {
                            val localIp = findLocalWifiIp()
                            _networkState.value = _networkState.value.copy(
                                isGroupOwner = info.isGroupOwner,
                                localIpAddress = localIp
                            )
                            appendEvent(
                                if (info.isGroupOwner) "Wi-Fi Direct Group Owner ready ($localIp)"
                                else "Joined Wi-Fi Direct group (GO ${info.groupOwnerAddress?.hostAddress})"
                            )
                            if (!info.isGroupOwner && info.groupOwnerAddress != null) {
                                connectTcpToPeer(
                                    hostAddress = info.groupOwnerAddress.hostAddress ?: return@requestConnectionInfo,
                                    port = MESH_TCP_PORT
                                )
                            }
                        } else {
                            _networkState.value = _networkState.value.copy(isGroupOwner = false)
                        }
                    }
                }
            }
        }
    }

    fun setActiveChatPeer(peerUsername: String?) {
        activeChatPeerId = peerUsername
    }

    fun onAppForegrounded() {
        isAppInForeground = true
        syncMeshLifecycle()
    }

    fun onAppBackgrounded() {
        isAppInForeground = false
        if (!currentSettings.backgroundRunningEnabled) {
            appendEvent("Background Running OFF — closing Wi-Fi sockets & stopping service")
            stopMesh()
        }
    }

    fun startCoordinator() {
        if (coordinatorJob != null) return
        batteryOptimizationManager.startMonitoring()
        coordinatorJob = scope.launch {
            combine(
                authRepository.activeAccount,
                preferencesRepository.settingsFlow
            ) { account, settings ->
                account to settings
            }.collect { (account, settings) ->
                val previous = currentAccount
                currentAccount = account
                currentSettings = settings
                batteryOptimizationManager.refreshState(settings)

                if (account == null) {
                    stopMesh()
                } else {
                    if (previous?.username != account.username ||
                        previous?.displayName != account.displayName
                    ) {
                        broadcastHelloToAll()
                    }
                    syncMeshLifecycle()
                }
            }
        }
    }

    fun onPermissionsUpdated() {
        syncMeshLifecycle()
    }

    fun forceManualScanBurst() {
        val account = currentAccount ?: return
        if (!PermissionHelper.hasWifiMeshPermissions(appContext)) return
        scope.launch {
            registerLocalDnsSdService(account)
            discoverDnsSdServices()
            startMdnsRegistrationAndDiscovery(account)
            sendUdpPresenceBeacon(account)
            appendEvent("Wi-Fi Direct DNS-SD + mDNS + Hotspot UDP scan triggered")
        }
    }

    fun syncMeshLifecycle() {
        val account = currentAccount
        val hasPermissions = PermissionHelper.hasWifiMeshPermissions(appContext)
        _networkState.value = _networkState.value.copy(permissionsGranted = hasPermissions)

        if (account == null || !hasPermissions) {
            if (!hasPermissions) {
                _networkState.value = _networkState.value.copy(
                    statusBanner = "Grant Wi-Fi / Location permissions for offline discovery"
                )
            }
            return
        }

        if (!isAppInForeground && !currentSettings.backgroundRunningEnabled) {
            stopMesh()
            return
        }

        if (!_networkState.value.isMeshRunning) {
            startMesh(account)
        }

        val batteryOk = batteryOptimizationManager.telemetry.value.isRelayAllowedByBattery
        if (currentSettings.backgroundRunningEnabled) {
            MeshRelayService.startOrUpdate(
                context = appContext,
                peerCount = _networkState.value.directPeersCount,
                relayedCount = _networkState.value.packetsRelayedCount,
                extenderOn = currentSettings.meshExtenderEnabled && batteryOk
            )
            MeshMaintenanceWorker.schedule(appContext)
        } else {
            MeshRelayService.stop(appContext)
            MeshMaintenanceWorker.cancel(appContext)
        }
    }

    private fun startMesh(account: LocalAccountEntity) {
        initWifiP2p()
        startTcpServer()
        startUdpBeaconListener()
        registerLocalDnsSdService(account)
        startMdnsRegistrationAndDiscovery(account)

        _networkState.value = _networkState.value.copy(
            isMeshRunning = true,
            localIpAddress = findLocalWifiIp(),
            statusBanner = "Wi-Fi Direct + mDNS Mesh active (${currentSettings.powerProfile.title})"
        )
        startAdaptiveDiscoveryLoop(account)
        appendEvent("Wi-Fi Direct + mDNS Mesh node started (@${account.username})")
    }

    fun stopMesh() {
        discoveryLoopJob?.cancel()
        discoveryLoopJob = null
        serverAcceptJob?.cancel()
        serverAcceptJob = null
        udpListenJob?.cancel()
        udpListenJob = null

        runCatching { serverSocket?.close() }
        serverSocket = null
        runCatching { udpBeaconSocket?.close() }
        udpBeaconSocket = null

        activeSockets.values.forEach { session ->
            runCatching { session.socket.close() }
        }
        activeSockets.clear()
        discoveredServices.clear()
        meshRouter.clear()

        stopMdns()
        teardownWifiP2p()
        MeshRelayService.stop(appContext)
        MeshMaintenanceWorker.cancel(appContext)

        scope.launch { chatRepository.markAllPeersOffline() }

        _networkState.value = MeshNetworkUiState(
            permissionsGranted = PermissionHelper.hasWifiMeshPermissions(appContext),
            statusBanner = "Wi-Fi sockets closed"
        )
    }

    private fun initWifiP2p() {
        val manager = wifiP2pManager ?: return
        if (p2pChannel == null) {
            p2pChannel = manager.initialize(appContext, appContext.mainLooper, null)
        }
        if (!receiverRegistered) {
            val filter = IntentFilter().apply {
                addAction(WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_THIS_DEVICE_CHANGED_ACTION)
            }
            ContextCompat.registerReceiver(
                appContext,
                p2pReceiver,
                filter,
                ContextCompat.RECEIVER_EXPORTED
            )
            receiverRegistered = true
        }
    }

    @SuppressLint("MissingPermission")
    private fun teardownWifiP2p() {
        if (receiverRegistered) {
            runCatching { appContext.unregisterReceiver(p2pReceiver) }
            receiverRegistered = false
        }
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        if (PermissionHelper.hasWifiMeshPermissions(appContext)) {
            localServiceInfo?.let { runCatching { manager.removeLocalService(channel, it, null) } }
            serviceRequest?.let { runCatching { manager.removeServiceRequest(channel, it, null) } }
            runCatching { manager.stopPeerDiscovery(channel, null) }
            runCatching { manager.removeGroup(channel, null) }
        }
        localServiceInfo = null
        serviceRequest = null
    }

    /**
     * mDNS (NsdManager) registration & discovery over SoftAP / Mobile Hotspot / Wi-Fi LAN
     * so Windows PCs and Android devices seamlessly discover each other without internet.
     */
    private fun startMdnsRegistrationAndDiscovery(account: LocalAccountEntity) {
        val nsd = nsdManager ?: return
        stopMdns()

        runCatching {
            val lock = wifiManager?.createMulticastLock("MeshChatMdnsLock")
            lock?.setReferenceCounted(false)
            lock?.acquire()
            multicastLock = lock
        }

        val serviceInfo = NsdServiceInfo().apply {
            serviceName = "MeshChat-${account.username.take(16)}"
            serviceType = MDNS_SERVICE_TYPE
            port = MESH_TCP_PORT
            setAttribute("u", account.username.take(24))
            setAttribute("n", account.displayName.take(28))
            setAttribute("k", CryptoManager.fingerprintOf(account.publicKeyBase64).take(14))
        }

        val regListener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) {
                registeredNsdServiceName = info.serviceName
                _networkState.value = _networkState.value.copy(isMdnsActive = true)
            }

            override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                Log.w(TAG, "mDNS register failed: $errorCode")
            }

            override fun onServiceUnregistered(info: NsdServiceInfo) {
                _networkState.value = _networkState.value.copy(isMdnsActive = false)
            }

            override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) = Unit
        }
        nsdRegistrationListener = regListener
        runCatching {
            nsd.registerService(serviceInfo, NsdManager.PROTOCOL_DNS_SD, regListener)
        }

        val discListener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {
                _networkState.value = _networkState.value.copy(isMdnsActive = true)
            }

            override fun onServiceFound(service: NsdServiceInfo) {
                if (service.serviceType != MDNS_SERVICE_TYPE && !service.serviceType.contains("_meshchat")) return
                if (service.serviceName == registeredNsdServiceName) return
                resolveMdnsService(nsd, service)
            }

            override fun onServiceLost(service: NsdServiceInfo) {
                appendEvent("mDNS peer left LAN (${service.serviceName})")
            }

            override fun onDiscoveryStopped(serviceType: String) = Unit
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                runCatching { nsd.stopServiceDiscovery(this) }
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                runCatching { nsd.stopServiceDiscovery(this) }
            }
        }
        nsdDiscoveryListener = discListener
        runCatching {
            nsd.discoverServices(MDNS_SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, discListener)
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveMdnsService(nsd: NsdManager, service: NsdServiceInfo) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            runCatching {
                nsd.registerServiceInfoCallback(
                    service,
                    { it.run() },
                    object : NsdManager.ServiceInfoCallback {
                        override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) = Unit
                        override fun onServiceUpdated(serviceInfo: NsdServiceInfo) {
                            handleResolvedMdnsInfo(serviceInfo)
                            runCatching { nsd.unregisterServiceInfoCallback(this) }
                        }

                        override fun onServiceLost() = Unit
                        override fun onServiceInfoCallbackUnregistered() = Unit
                    }
                )
            }
        } else {
            runCatching {
                nsd.resolveService(
                    service,
                    object : NsdManager.ResolveListener {
                        override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) = Unit
                        override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                            handleResolvedMdnsInfo(serviceInfo)
                        }
                    }
                )
            }
        }
    }

    private fun handleResolvedMdnsInfo(info: NsdServiceInfo) {
        val self = currentAccount ?: return
        val hostIp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            info.hostAddresses.firstOrNull { it is Inet4Address }?.hostAddress
        } else {
            @Suppress("DEPRECATION")
            info.host?.hostAddress
        } ?: return

        val attrs = info.attributes
        val username = attrs["u"]?.let { String(it, Charsets.UTF_8) }?.trim()
            ?: info.serviceName.removePrefix("MeshChat-")
        val displayName = attrs["n"]?.let { String(it, Charsets.UTF_8) }?.trim()
            ?.ifBlank { username } ?: username
        val keyFp = attrs["k"]?.let { String(it, Charsets.UTF_8) }.orEmpty()

        if (username.isBlank() || username == self.username) return
        val port = if (info.port > 0) info.port else MESH_TCP_PORT

        discoveredServices[hostIp] = DiscoveredWifiServicePeer(
            deviceAddress = hostIp,
            username = username,
            displayName = displayName,
            keyFingerprint = keyFp,
            transportLabel = "mDNS / Hotspot LAN",
            tcpPort = port
        )
        _networkState.value = _networkState.value.copy(
            discoveredPreConnectPeers = discoveredServices.values.sortedByDescending { it.lastSeenMs }
        )
        appendEvent("mDNS resolved $displayName (@$username) at $hostIp:$port")
        connectTcpToPeer(hostIp, port)
    }

    private fun stopMdns() {
        val nsd = nsdManager
        nsdRegistrationListener?.let { listener ->
            runCatching { nsd?.unregisterService(listener) }
        }
        nsdDiscoveryListener?.let { listener ->
            runCatching { nsd?.stopServiceDiscovery(listener) }
        }
        nsdRegistrationListener = null
        nsdDiscoveryListener = null
        registeredNsdServiceName = null
        runCatching {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        }
        multicastLock = null
    }

    @SuppressLint("MissingPermission")
    private fun registerLocalDnsSdService(account: LocalAccountEntity) {
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        if (!PermissionHelper.hasWifiMeshPermissions(appContext)) return

        val txtRecord = mapOf(
            "u" to account.username.take(24),
            "n" to account.displayName.take(28),
            "k" to CryptoManager.fingerprintOf(account.publicKeyBase64).take(14),
            "p" to MESH_TCP_PORT.toString()
        )
        localServiceInfo?.let { runCatching { manager.removeLocalService(channel, it, null) } }
        val service = WifiP2pDnsSdServiceInfo.newInstance(
            DNS_SD_INSTANCE_NAME,
            DNS_SD_SERVICE_TYPE,
            txtRecord
        )
        localServiceInfo = service

        manager.addLocalService(channel, service, object : WifiP2pManager.ActionListener {
            override fun onSuccess() {
                _networkState.value = _networkState.value.copy(isDnsSdAdvertising = true)
            }

            override fun onFailure(reason: Int) {
                _networkState.value = _networkState.value.copy(isDnsSdAdvertising = false)
                Log.w(TAG, "DNS-SD addLocalService failed: $reason")
            }
        })
    }

    @SuppressLint("MissingPermission")
    private fun discoverDnsSdServices() {
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        if (!PermissionHelper.hasWifiMeshPermissions(appContext)) return

        manager.setDnsSdResponseListeners(
            channel,
            { _, _, _ -> /* service instance callback */ },
            { fullDomainName, record, srcDevice ->
                if (!fullDomainName.contains(DNS_SD_INSTANCE_NAME, ignoreCase = true) &&
                    record["u"] == null
                ) return@setDnsSdResponseListeners

                val peerUsername = record["u"]?.trim().orEmpty()
                val peerDisplayName = record["n"]?.trim().orEmpty().ifBlank { peerUsername }
                val keyFp = record["k"].orEmpty()
                val port = record["p"]?.toIntOrNull() ?: MESH_TCP_PORT
                val self = currentAccount ?: return@setDnsSdResponseListeners
                if (peerUsername.isBlank() || peerUsername == self.username) return@setDnsSdResponseListeners

                val discovered = DiscoveredWifiServicePeer(
                    deviceAddress = srcDevice.deviceAddress,
                    username = peerUsername,
                    displayName = peerDisplayName,
                    keyFingerprint = keyFp,
                    transportLabel = "Wi-Fi Direct DNS-SD",
                    tcpPort = port
                )
                discoveredServices[srcDevice.deviceAddress] = discovered
                _networkState.value = _networkState.value.copy(
                    discoveredPreConnectPeers = discoveredServices.values.sortedByDescending { it.lastSeenMs }
                )
                appendEvent("DNS-SD found $peerDisplayName (@$peerUsername) before connecting")
                scope.launch {
                    chatRepository.upsertDiscoveredPeer(
                        username = peerUsername,
                        displayName = peerDisplayName,
                        publicKeyBase64 = "",
                        reachability = PeerReachability.DIRECT,
                        hopCount = 1,
                        viaPeerName = null,
                        deviceAddress = srcDevice.deviceAddress
                    )
                }
            }
        )

        serviceRequest?.let { runCatching { manager.removeServiceRequest(channel, it, null) } }
        val request = WifiP2pDnsSdServiceRequest.newInstance()
        serviceRequest = request
        manager.addServiceRequest(channel, request, object : WifiP2pManager.ActionListener {
            override fun onSuccess() {
                manager.discoverServices(channel, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        _networkState.value = _networkState.value.copy(isDiscovering = true)
                    }

                    override fun onFailure(reason: Int) {
                        _networkState.value = _networkState.value.copy(isDiscovering = false)
                        Log.w(TAG, "discoverServices failed: $reason")
                    }
                })
            }

            override fun onFailure(reason: Int) {
                Log.w(TAG, "addServiceRequest failed: $reason")
            }
        })
    }

    @SuppressLint("MissingPermission")
    fun connectToDiscoveredWifiPeer(deviceOrIpAddress: String) {
        // If discovered via mDNS/LAN IP, connect TCP directly; otherwise initiate Wi-Fi Direct P2P group
        if (deviceOrIpAddress.count { it == '.' } == 3) {
            connectTcpToPeer(deviceOrIpAddress, MESH_TCP_PORT)
            return
        }
        val manager = wifiP2pManager ?: return
        val channel = p2pChannel ?: return
        if (!PermissionHelper.hasWifiMeshPermissions(appContext)) return

        val config = WifiP2pConfig().apply {
            this.deviceAddress = deviceOrIpAddress
            wps.setup = WpsInfo.PBC
        }
        manager.connect(channel, config, object : WifiP2pManager.ActionListener {
            override fun onSuccess() {
                appendEvent("Initiated Wi-Fi Direct P2P handshake ($deviceOrIpAddress)")
            }

            override fun onFailure(reason: Int) {
                appendEvent("Wi-Fi Direct connect failed (code $reason)")
            }
        })
    }

    private fun startAdaptiveDiscoveryLoop(account: LocalAccountEntity) {
        discoveryLoopJob?.cancel()
        discoveryLoopJob = scope.launch {
            while (isActive && currentAccount != null && PermissionHelper.hasWifiMeshPermissions(appContext)) {
                val (activeMs, sleepMs) = batteryOptimizationManager.computeEffectiveSchedule(currentSettings)
                _networkState.value = _networkState.value.copy(
                    dutyCycleSleeping = false,
                    localIpAddress = findLocalWifiIp(),
                    statusBanner = batteryOptimizationManager.telemetry.value.throttleReason
                        ?: "Wi-Fi Direct + mDNS Scanning (${currentSettings.powerProfile.title})"
                )
                discoverDnsSdServices()
                sendUdpPresenceBeacon(account)
                delay(activeMs)

                if (sleepMs > 0 && isActive) {
                    _networkState.value = _networkState.value.copy(
                        isDiscovering = false,
                        dutyCycleSleeping = true,
                        statusBanner = "Duty-cycle sleep (${sleepMs / 1000}s) • Sockets kept alive"
                    )
                    delay(sleepMs)
                }
            }
        }
    }

    private fun startTcpServer() {
        serverAcceptJob?.cancel()
        serverAcceptJob = scope.launch {
            val server = runCatching {
                ServerSocket(MESH_TCP_PORT).apply { reuseAddress = true }
            }.getOrNull() ?: return@launch
            serverSocket = server

            while (isActive && !server.isClosed) {
                val clientSocket = runCatching { server.accept() }.getOrNull() ?: break
                handleAcceptedOrConnectedSocket(clientSocket)
            }
        }
    }

    private fun connectTcpToPeer(hostAddress: String, port: Int) {
        val alreadyConnected = activeSockets.values.any { it.remoteIp == hostAddress && !it.socket.isClosed }
        if (alreadyConnected) return

        scope.launch {
            val socket = runCatching { Socket(hostAddress, port) }.getOrNull() ?: return@launch
            handleAcceptedOrConnectedSocket(socket)
        }
    }

    private fun handleAcceptedOrConnectedSocket(socket: Socket) {
        val remoteIp = socket.inetAddress?.hostAddress
        val linkId = "${remoteIp ?: "peer"}:${socket.port}"
        val input = DataInputStream(socket.getInputStream())
        val output = DataOutputStream(socket.getOutputStream())
        val session = SocketSession(linkId = linkId, socket = socket, output = output, remoteIp = remoteIp)
        activeSockets[linkId] = session

        scope.launch {
            sendHelloToLink(linkId)
            try {
                while (isActive && !socket.isClosed) {
                    val frameLength = input.readInt()
                    if (frameLength <= 0 || frameLength > MeshPacket.MAX_FRAME_BYTES) break
                    val frameBytes = ByteArray(frameLength)
                    input.readFully(frameBytes)
                    val packet = MeshPacket.fromJsonBytes(frameBytes) ?: continue
                    processIncomingPacket(linkId, packet)
                }
            } catch (_: Throwable) {
                // Socket closed normally on disconnect
            } finally {
                activeSockets.remove(linkId)
                runCatching { socket.close() }
                val (removed, updatedRoutes) = meshRouter.unregisterLink(linkId)
                if (removed != null) {
                    appendEvent("Wi-Fi link closed (@${removed.username})")
                    if (updatedRoutes.none { it.peerId == removed.username }) {
                        val existing = chatRepository.getPeer(removed.username)
                        if (existing != null) {
                            chatRepository.upsertDiscoveredPeer(
                                username = existing.username,
                                displayName = existing.displayName,
                                publicKeyBase64 = existing.publicKeyBase64,
                                reachability = PeerReachability.OFFLINE,
                                hopCount = 0,
                                viaPeerName = null
                            )
                        }
                    }
                    syncRoutesToDatabase(updatedRoutes)
                }
            }
        }
    }

    private fun startUdpBeaconListener() {
        udpListenJob?.cancel()
        udpListenJob = scope.launch {
            val socket = runCatching {
                DatagramSocket(MESH_UDP_PORT).apply { broadcast = true; reuseAddress = true }
            }.getOrNull() ?: return@launch
            udpBeaconSocket = socket
            val buf = ByteArray(4096)

            while (isActive && !socket.isClosed) {
                val dgram = DatagramPacket(buf, buf.size)
                val received = runCatching { socket.receive(dgram) }.isSuccess
                if (!received) break
                val msg = String(dgram.data, 0, dgram.length, Charsets.UTF_8)
                val senderIp = dgram.address?.hostAddress ?: continue
                if (senderIp == findLocalWifiIp()) continue

                if (msg.startsWith("MESHCHAT_BEACON|")) {
                    val parts = msg.split("|")
                    if (parts.size >= 3) {
                        val peerUsername = parts[1]
                        val peerDisplayName = parts[2]
                        val self = currentAccount ?: continue
                        if (peerUsername != self.username) {
                            discoveredServices[senderIp] = DiscoveredWifiServicePeer(
                                deviceAddress = senderIp,
                                username = peerUsername,
                                displayName = peerDisplayName,
                                keyFingerprint = "",
                                transportLabel = "Hotspot UDP LAN",
                                tcpPort = MESH_TCP_PORT
                            )
                            _networkState.value = _networkState.value.copy(
                                discoveredPreConnectPeers = discoveredServices.values
                                    .sortedByDescending { it.lastSeenMs }
                            )
                            connectTcpToPeer(senderIp, MESH_TCP_PORT)
                        }
                    }
                }
            }
        }
    }

    private fun sendUdpPresenceBeacon(account: LocalAccountEntity) {
        val payload = "MESHCHAT_BEACON|${account.username}|${account.displayName}".toByteArray(Charsets.UTF_8)
        runCatching {
            val socket = udpBeaconSocket ?: DatagramSocket().apply { broadcast = true }
            val targets = collectBroadcastAddresses()
            targets.forEach { addr ->
                runCatching {
                    socket.send(DatagramPacket(payload, payload.size, addr, MESH_UDP_PORT))
                }
            }
        }
    }

    private fun collectBroadcastAddresses(): List<InetAddress> {
        val result = linkedSetOf<InetAddress>()
        runCatching {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            if (interfaces != null) {
                for (iface in interfaces) {
                    if (!iface.isUp || iface.isLoopback) continue
                    iface.interfaceAddresses.forEach { ifaceAddr ->
                        ifaceAddr.broadcast?.let { result += it }
                    }
                }
            }
        }
        // Standard SoftAP / Hotspot / Wi-Fi Direct subnet broadcast fallbacks (Android & Windows)
        listOf(
            "192.168.43.255",  // Android Wi-Fi Hotspot
            "192.168.49.255",  // Android Wi-Fi Direct
            "192.168.137.255", // Windows Mobile Hotspot
            "255.255.255.255"
        ).forEach { host ->
            runCatching { result += InetAddress.getByName(host) }
        }
        return result.toList()
    }

    private suspend fun processIncomingPacket(fromLinkId: String, packet: MeshPacket) {
        val account = currentAccount ?: return
        val canRelayBattery = batteryOptimizationManager.refreshState(currentSettings).isRelayAllowedByBattery

        val decision = meshRouter.handleIncomingPacket(
            fromLinkId = fromLinkId,
            packet = packet,
            localUsername = account.username,
            meshExtenderEnabled = currentSettings.meshExtenderEnabled,
            canRelayForBattery = canRelayBattery,
            maxConfiguredHops = currentSettings.hopLimit
        )

        when (decision) {
            MeshRoutingDecision.DuplicateDropped -> Unit
            is MeshRoutingDecision.HelloProcessed -> {
                syncRoutesToDatabase(decision.activeRoutes)
                if (decision.topologyChanged) {
                    appendEvent("Mesh routes updated (${decision.activeRoutes.size} reachable)")
                    broadcastHelloToAll()
                    meshRouter.drainStoreAndForwardForNewLink(fromLinkId).forEach { buffered ->
                        sendFrameToLink(fromLinkId, buffered.toJsonBytes())
                    }
                    flushPendingOutbox()
                }
            }
            is MeshRoutingDecision.DeliverToLocal -> {
                handleLocalDelivery(account, decision.packet, fromLinkId)
            }
            is MeshRoutingDecision.ForwardPacket -> {
                val bytes = decision.forwardedPacket.toJsonBytes()
                decision.targetLinkIds.forEach { link -> sendFrameToLink(link, bytes) }
                val count = _networkState.value.packetsRelayedCount + 1
                _networkState.value = _networkState.value.copy(packetsRelayedCount = count)
                appendEvent(
                    "Meshtastic Relay: ${decision.forwardedPacket.senderId} → " +
                        "${decision.forwardedPacket.receiverId} (HopCount=${decision.forwardedPacket.hopCount})"
                )
                syncMeshLifecycle()
            }
            is MeshRoutingDecision.RelayBlocked -> {
                appendEvent("Relay skipped: ${decision.reason}")
            }
        }
    }

    private suspend fun handleLocalDelivery(
        account: LocalAccountEntity,
        packet: MeshPacket,
        fromLinkId: String
    ) {
        val privateKey = authRepository.getActivePrivateKey() ?: return
        when (packet.type) {
            MeshPacketType.ACK -> {
                chatRepository.updateMessageDelivery(
                    messageId = packet.ackForPacketId,
                    status = MessageDeliveryStatus.DELIVERED,
                    hopCount = packet.hopsTraversed(),
                    viaPath = packet.visitedNodes.joinToString(" → ")
                )
                appendEvent("Delivery ACK from @${packet.senderId} (${packet.hopsTraversed()} hops)")
            }
            MeshPacketType.TEXT, MeshPacketType.IMAGE -> {
                val decrypted = runCatching {
                    CryptoManager.decryptFromPeer(
                        cipherTextBase64 = packet.encryptedPayload,
                        ivBase64 = packet.iv,
                        receiverPrivateKeyBase64 = privateKey,
                        senderPublicKeyBase64 = packet.senderPublicKey
                    )
                }.getOrNull()

                val isImage = packet.type == MeshPacketType.IMAGE
                var mediaPath: String? = null
                val bodyText = if (isImage) {
                    if (decrypted != null) {
                        val imgBytes = runCatching { Base64.decode(decrypted, Base64.NO_WRAP) }.getOrNull()
                        if (imgBytes != null) {
                            mediaPath = ImageCompressionHelper.saveIncomingImageBytes(
                                appContext,
                                packet.packetId,
                                imgBytes
                            )
                        }
                    }
                    "Photo"
                } else {
                    decrypted ?: "[Encrypted payload could not be verified]"
                }

                val entity = MessageEntity(
                    id = packet.packetId,
                    ownerUsername = account.username,
                    conversationPeerId = packet.senderId,
                    senderId = packet.senderId,
                    receiverId = account.username,
                    content = bodyText,
                    messageType = if (isImage) ChatMessageKind.IMAGE.name else ChatMessageKind.TEXT.name,
                    mediaLocalPath = mediaPath,
                    timestamp = packet.timestamp,
                    isOutgoing = false,
                    status = MessageDeliveryStatus.DELIVERED.name,
                    hopCount = packet.hopsTraversed(),
                    viaPath = packet.visitedNodes.joinToString(" → ")
                )

                val saved = chatRepository.saveIncomingMessage(
                    message = entity,
                    previewText = if (isImage) "Photo" else bodyText,
                    senderDisplayName = packet.senderName,
                    senderPublicKey = packet.senderPublicKey,
                    isCurrentlyOpenChat = activeChatPeerId == packet.senderId
                )
                if (saved) {
                    sendDeliveryAck(account, packet, fromLinkId)
                    appendEvent("Received ${if (isImage) "photo" else "text"} from @${packet.senderId}")
                }
            }
            MeshPacketType.CALL_OFFER -> {
                val peerIp = packet.senderIp ?: activeSockets[fromLinkId]?.remoteIp
                    ?: meshRouter.getRoute(packet.senderId)?.ipAddress
                voiceCallEngine.setIncomingRinging(
                    callId = packet.packetId,
                    peerUsername = packet.senderId,
                    peerDisplayName = packet.senderName,
                    peerIp = peerIp,
                    peerUdpPort = packet.voiceUdpPort
                )
                appendEvent("Incoming Wi-Fi voice call from @${packet.senderId}")
            }
            MeshPacketType.CALL_ACCEPT -> {
                val peerIp = packet.senderIp ?: activeSockets[fromLinkId]?.remoteIp
                    ?: meshRouter.getRoute(packet.senderId)?.ipAddress
                voiceCallEngine.startActiveCall(peerIp, packet.voiceUdpPort)
                appendEvent("Voice call accepted by @${packet.senderId}")
            }
            MeshPacketType.CALL_DECLINE -> {
                voiceCallEngine.endCall("Call declined by @${packet.senderId}")
            }
            MeshPacketType.CALL_END -> {
                voiceCallEngine.endCall("Call ended by @${packet.senderId}")
            }
            MeshPacketType.HELLO -> Unit
        }
    }

    private fun sendDeliveryAck(account: LocalAccountEntity, original: MeshPacket, fromLinkId: String) {
        val ack = MeshPacket(
            type = MeshPacketType.ACK,
            senderId = account.username,
            senderName = account.displayName,
            senderPublicKey = account.publicKeyBase64,
            receiverId = original.senderId,
            hopCount = currentSettings.hopLimit,
            maxHops = currentSettings.hopLimit,
            visitedNodes = listOf(account.username),
            ackForPacketId = original.packetId
        )
        meshRouter.markPacketSeenLocally(ack.packetId)
        val targets = meshRouter.resolveOutboundLinks(original.senderId).ifEmpty { listOf(fromLinkId) }
        val bytes = ack.toJsonBytes()
        targets.forEach { sendFrameToLink(it, bytes) }
    }

    suspend fun sendTextMessage(targetPeerId: String, plaintext: String) {
        sendMessageInternal(
            targetPeerId = targetPeerId,
            kind = ChatMessageKind.TEXT,
            displayContent = plaintext,
            rawPayloadToEncrypt = plaintext,
            localMediaPath = null
        )
    }

    suspend fun sendImageMessage(targetPeerId: String, imageUri: Uri) {
        val imageId = UUID.randomUUID().toString()
        val compressed = ImageCompressionHelper.compressAndSaveFromUri(appContext, imageUri, imageId)
            ?: return
        val base64Bytes = Base64.encodeToString(compressed.jpegBytes, Base64.NO_WRAP)
        sendMessageInternal(
            targetPeerId = targetPeerId,
            kind = ChatMessageKind.IMAGE,
            displayContent = "Photo",
            rawPayloadToEncrypt = base64Bytes,
            localMediaPath = compressed.localFilePath,
            forcedMessageId = imageId
        )
    }

    private suspend fun sendMessageInternal(
        targetPeerId: String,
        kind: ChatMessageKind,
        displayContent: String,
        rawPayloadToEncrypt: String,
        localMediaPath: String?,
        forcedMessageId: String = UUID.randomUUID().toString()
    ) {
        val account = currentAccount ?: return
        val privateKey = authRepository.getActivePrivateKey() ?: return
        val peer = chatRepository.getPeer(targetPeerId)
        val route = meshRouter.getRoute(targetPeerId)
        val targetPubKey = route?.publicKeyBase64?.ifBlank { peer?.publicKeyBase64.orEmpty() }
            ?: peer?.publicKeyBase64.orEmpty()

        val now = System.currentTimeMillis()
        val entity = MessageEntity(
            id = forcedMessageId,
            ownerUsername = account.username,
            conversationPeerId = targetPeerId,
            senderId = account.username,
            receiverId = targetPeerId,
            content = displayContent,
            messageType = kind.name,
            mediaLocalPath = localMediaPath,
            timestamp = now,
            isOutgoing = true,
            status = MessageDeliveryStatus.PENDING.name,
            hopCount = route?.hopCount ?: 1,
            viaPath = route?.viaNodeName.orEmpty()
        )
        chatRepository.saveOutgoingMessage(entity, displayContent)

        if (targetPubKey.isBlank()) {
            appendEvent("Queued for @$targetPeerId (awaiting ECDH key handshake)")
            return
        }

        val links = meshRouter.resolveOutboundLinks(targetPeerId)
        if (links.isEmpty()) {
            appendEvent("Peer @$targetPeerId offline — saved in outbox")
            return
        }

        transmitEncryptedPacket(
            account = account,
            privateKey = privateKey,
            targetPeerId = targetPeerId,
            targetPublicKey = targetPubKey,
            packetId = forcedMessageId,
            packetType = if (kind == ChatMessageKind.IMAGE) MeshPacketType.IMAGE else MeshPacketType.TEXT,
            rawPayload = rawPayloadToEncrypt,
            timestamp = now,
            links = links,
            isDirect = route?.isDirect == true
        )
    }

    private suspend fun transmitEncryptedPacket(
        account: LocalAccountEntity,
        privateKey: String,
        targetPeerId: String,
        targetPublicKey: String,
        packetId: String,
        packetType: MeshPacketType,
        rawPayload: String,
        timestamp: Long,
        links: List<String>,
        isDirect: Boolean
    ) {
        val encrypted = CryptoManager.encryptForPeer(rawPayload, privateKey, targetPublicKey)
        val hopLimit = currentSettings.hopLimit
        val packet = MeshPacket(
            packetId = packetId,
            type = packetType,
            senderId = account.username,
            senderName = account.displayName,
            senderPublicKey = account.publicKeyBase64,
            receiverId = targetPeerId,
            hopCount = hopLimit,
            maxHops = hopLimit,
            visitedNodes = listOf(account.username),
            encryptedPayload = encrypted.cipherTextBase64,
            iv = encrypted.ivBase64,
            timestamp = timestamp
        )
        meshRouter.markPacketSeenLocally(packet.packetId)
        val bytes = packet.toJsonBytes()
        links.forEach { sendFrameToLink(it, bytes) }
        val status = if (isDirect) MessageDeliveryStatus.SENT else MessageDeliveryStatus.RELAYED
        chatRepository.updateMessageDelivery(packetId, status)
    }

    suspend fun flushPendingOutbox() {
        val account = currentAccount ?: return
        val privateKey = authRepository.getActivePrivateKey() ?: return
        val pending = chatRepository.getPendingOutgoingMessages(account.username)
        pending.forEach { msg ->
            val route = meshRouter.getRoute(msg.receiverId)
            val peer = chatRepository.getPeer(msg.receiverId)
            val pubKey = route?.publicKeyBase64?.ifBlank { peer?.publicKeyBase64.orEmpty() }
                ?: peer?.publicKeyBase64.orEmpty()
            val links = meshRouter.resolveOutboundLinks(msg.receiverId)
            if (pubKey.isNotBlank() && links.isNotEmpty()) {
                val rawPayload = if (msg.kindEnum() == ChatMessageKind.IMAGE && msg.mediaLocalPath != null) {
                    runCatching {
                        Base64.encodeToString(java.io.File(msg.mediaLocalPath).readBytes(), Base64.NO_WRAP)
                    }.getOrNull() ?: return@forEach
                } else {
                    msg.content
                }
                transmitEncryptedPacket(
                    account = account,
                    privateKey = privateKey,
                    targetPeerId = msg.receiverId,
                    targetPublicKey = pubKey,
                    packetId = msg.id,
                    packetType = if (msg.kindEnum() == ChatMessageKind.IMAGE) MeshPacketType.IMAGE else MeshPacketType.TEXT,
                    rawPayload = rawPayload,
                    timestamp = msg.timestamp,
                    links = links,
                    isDirect = route?.isDirect == true
                )
            }
        }
    }

    fun initiateVoiceCall(targetPeerId: String, targetDisplayName: String) {
        val account = currentAccount ?: return
        val route = meshRouter.getRoute(targetPeerId)
        val localUdpPort = voiceCallEngine.ensureSocketBound()
        val callId = UUID.randomUUID().toString()
        voiceCallEngine.setOutgoingRinging(
            callId = callId,
            peerUsername = targetPeerId,
            peerDisplayName = targetDisplayName,
            peerIp = route?.ipAddress
        )
        sendCallSignal(
            account = account,
            targetPeerId = targetPeerId,
            type = MeshPacketType.CALL_OFFER,
            packetId = callId,
            udpPort = localUdpPort
        )
        appendEvent("Placed Wi-Fi voice call to @$targetPeerId")
    }

    fun acceptIncomingVoiceCall() {
        val account = currentAccount ?: return
        val call = voiceCallEngine.callState.value
        val localUdpPort = voiceCallEngine.ensureSocketBound()
        sendCallSignal(
            account = account,
            targetPeerId = call.peerUsername,
            type = MeshPacketType.CALL_ACCEPT,
            packetId = UUID.randomUUID().toString(),
            udpPort = localUdpPort
        )
        voiceCallEngine.startActiveCall(call.peerIp, call.peerUdpPort)
    }

    fun declineIncomingVoiceCall() {
        val account = currentAccount ?: return
        val call = voiceCallEngine.callState.value
        sendCallSignal(
            account = account,
            targetPeerId = call.peerUsername,
            type = MeshPacketType.CALL_DECLINE,
            packetId = UUID.randomUUID().toString(),
            udpPort = 0
        )
        voiceCallEngine.endCall("Call declined")
    }

    fun endActiveVoiceCall() {
        val account = currentAccount
        val call = voiceCallEngine.callState.value
        if (account != null && call.peerUsername.isNotBlank()) {
            sendCallSignal(
                account = account,
                targetPeerId = call.peerUsername,
                type = MeshPacketType.CALL_END,
                packetId = UUID.randomUUID().toString(),
                udpPort = 0
            )
        }
        voiceCallEngine.endCall()
    }

    private fun sendCallSignal(
        account: LocalAccountEntity,
        targetPeerId: String,
        type: MeshPacketType,
        packetId: String,
        udpPort: Int
    ) {
        scope.launch {
            val packet = MeshPacket(
                packetId = packetId,
                type = type,
                senderId = account.username,
                senderName = account.displayName,
                senderPublicKey = account.publicKeyBase64,
                receiverId = targetPeerId,
                hopCount = currentSettings.hopLimit,
                maxHops = currentSettings.hopLimit,
                visitedNodes = listOf(account.username),
                senderIp = findLocalWifiIp(),
                voiceUdpPort = udpPort
            )
            meshRouter.markPacketSeenLocally(packet.packetId)
            val bytes = packet.toJsonBytes()
            meshRouter.resolveOutboundLinks(targetPeerId).forEach { link ->
                sendFrameToLink(link, bytes)
            }
        }
    }

    private fun sendHelloToLink(linkId: String) {
        val account = currentAccount ?: return
        val hello = meshRouter.buildHelloPacket(
            localUsername = account.username,
            localDisplayName = account.displayName,
            localPublicKey = account.publicKeyBase64,
            localIp = findLocalWifiIp(),
            hopLimit = currentSettings.hopLimit
        )
        sendFrameToLink(linkId, hello.toJsonBytes())
    }

    private fun broadcastHelloToAll() {
        val account = currentAccount ?: return
        val links = meshRouter.getDirectLinks().map { it.linkId }
        if (links.isEmpty()) return
        val hello = meshRouter.buildHelloPacket(
            localUsername = account.username,
            localDisplayName = account.displayName,
            localPublicKey = account.publicKeyBase64,
            localIp = findLocalWifiIp(),
            hopLimit = currentSettings.hopLimit
        )
        val bytes = hello.toJsonBytes()
        links.forEach { sendFrameToLink(it, bytes) }
    }

    private fun sendFrameToLink(linkId: String, payloadBytes: ByteArray) {
        val session = activeSockets[linkId] ?: return
        scope.launch {
            runCatching {
                synchronized(session.output) {
                    session.output.writeInt(payloadBytes.size)
                    session.output.write(payloadBytes)
                    session.output.flush()
                }
            }.onFailure {
                runCatching { session.socket.close() }
                activeSockets.remove(linkId)
            }
        }
    }

    private fun syncRoutesToDatabase(routes: List<MeshRouteEntry>) {
        val directCount = routes.count { it.isDirect }
        val meshCount = routes.count { !it.isDirect }
        _networkState.value = _networkState.value.copy(
            directPeersCount = directCount,
            meshOnlyPeersCount = meshCount,
            activeRoutes = routes
        )
        scope.launch {
            routes.forEach { route ->
                chatRepository.upsertDiscoveredPeer(
                    username = route.peerId,
                    displayName = route.displayName,
                    publicKeyBase64 = route.publicKeyBase64,
                    reachability = if (route.isDirect) PeerReachability.DIRECT else PeerReachability.MESH,
                    hopCount = route.hopCount,
                    viaPeerName = route.viaNodeName,
                    ipAddress = route.ipAddress
                )
            }
        }
    }

    private fun findLocalWifiIp(): String? {
        return runCatching {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
            var fallbackWifiIp: String? = null
            for (iface in interfaces) {
                if (!iface.isUp || iface.isLoopback) continue
                val addrs = iface.inetAddresses
                for (addr in addrs) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (iface.name.contains("p2p", ignoreCase = true) || ip.startsWith("192.168.49.")) {
                            return ip
                        }
                        if (iface.name.contains("wlan", ignoreCase = true) ||
                            iface.name.contains("ap", ignoreCase = true)
                        ) {
                            fallbackWifiIp = ip
                        }
                    }
                }
            }
            fallbackWifiIp
        }.getOrNull()
    }

    private fun appendEvent(message: String) {
        val updated = (listOf(message) + _networkState.value.recentEvents).take(14)
        _networkState.value = _networkState.value.copy(recentEvents = updated)
    }

    companion object {
        private const val TAG = "WifiDirectMeshManager"
        private const val DNS_SD_INSTANCE_NAME = "_meshchat_node"
        private const val DNS_SD_SERVICE_TYPE = "_meshchat._tcp"
        private const val MDNS_SERVICE_TYPE = "_meshchat._tcp."
        const val MESH_TCP_PORT = 48210
        const val MESH_UDP_PORT = 48211
    }
}
