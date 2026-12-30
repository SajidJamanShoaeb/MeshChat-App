import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:wifi_iot/wifi_iot.dart';

import '../core/crypto/crypto_service.dart';
import '../core/db/local_database.dart';
import '../core/location/offline_location_helper.dart';
import '../core/media/image_compression_service.dart';
import '../models/mesh_models.dart';
import '../services/ble_mesh_service.dart';
import '../services/internet_sos_bridge_service.dart';
import '../services/voice_note_service.dart';
import 'mesh_router.dart';
import 'platform_bridge.dart';
import 'voice_call_engine.dart';

class _IncomingVideoTransfer {
  final String messageId;
  final String senderId;
  final String senderName;
  final String senderPublicKey;
  final String senderAvatarBase64;
  final String groupId;
  final String groupName;
  final String fileName;
  final int fileSizeBytes;
  final MessageKind kind;
  final String destPath;
  final String partPath;
  final String ckptPath;
  final int totalChunks;
  final List<int> selectedSegments;
  final String? replyToId;
  final String? replyToSender;
  final String? replyToPreview;
  int receivedChunks = 0;
  int receivedBytes = 0;
  int lastSpeedSampleMs = 0;
  int lastSpeedSampleBytes = 0;
  double currentSpeedBytesPerSec = 0.0;
  bool isPaused = false;
  bool isCancelled = false;

  _IncomingVideoTransfer({
    required this.messageId,
    required this.senderId,
    required this.senderName,
    required this.senderPublicKey,
    required this.senderAvatarBase64,
    this.groupId = '',
    this.groupName = '',
    required this.fileName,
    this.fileSizeBytes = 0,
    this.kind = MessageKind.video,
    required this.destPath,
    required this.partPath,
    required this.ckptPath,
    required this.totalChunks,
    this.selectedSegments = const [],
    this.replyToId,
    this.replyToSender,
    this.replyToPreview,
    this.receivedChunks = 0,
    this.receivedBytes = 0,
  });
}

class _SocketSession {
  final String linkId;
  final Socket socket;
  final String remoteIp;
  Future<void> queue = Future.value();
  bool closed = false;

  _SocketSession({
    required this.linkId,
    required this.socket,
    required this.remoteIp,
  });
}

class _LockedWifiTarget {
  final String ip;
  final int port;
  final int udpPort;
  final int lockedAtMs;

  const _LockedWifiTarget({
    required this.ip,
    required this.port,
    this.udpPort = WifiMeshEngine.meshUdpPort,
    required this.lockedAtMs,
  });
}

class _PendingAckTrack {
  final String packetId;
  final String targetPeerId;
  final String nextHopLinkId;
  final String nextHopPeerId;
  final MeshPacket packet;
  final int attempts;

  const _PendingAckTrack({
    required this.packetId,
    required this.targetPeerId,
    required this.nextHopLinkId,
    required this.nextHopPeerId,
    required this.packet,
    this.attempts = 0,
  });
}

class _QueuedRelayTask {
  final String fromLinkId;
  final MeshPacket packet;
  final String? bleDeviceId;

  const _QueuedRelayTask({
    required this.fromLinkId,
    required this.packet,
    this.bleDeviceId,
  });

  bool get isBle => bleDeviceId != null;
}

class WifiMeshEngine extends ChangeNotifier {
  static const int meshTcpPort = 45455;
  static const int meshUdpPort = 45456;
  static const List<int> tcpFallbackPorts = [45455, 45458, 45460, 0];
  static const List<int> udpFallbackPorts = [45456, 45459, 45461, 0];
  static const int voiceUdpPort = VoiceCallEngine.defaultVoiceUdpPort; // 45460
  static const String multicastGroup = '239.255.77.77';
  static const String mdnsServiceType = '_meshchat._tcp';
  static const int maxClusterClients = 8;
  static const int maxRelayPacketsPerSec = 50;
  static const int maxScreenOnRelayPacketsPerSec = 15;
  static const int maxRelayIngressQueue = 250;
  static const double dailyBatteryBudgetLimitPct = 12.0;
  static const int mediaRelayBurstLimitBytes = MeshPacket.relaySegmentSizeBytes;
  static const int mediaRelayCooldownMs = 20000;
  static const int callInviteMaxAgeMs = 25000;
  static const int maxGroupCallHops = 2;
  static const int wakeFlagChat = 1;
  static const int wakeFlagMedia = 2;
  static const int wakeFlagCall = 3;
  static const int wakeFlagSos = 4;

  final LocalDatabase db;
  final VoiceCallEngine voiceCallEngine;
  final MeshRouter _router = MeshRouter();
  late final BleMeshService _bleService;
  late final InternetSosBridgeService _internetSosBridge;

  ServerSocket? _serverSocket;
  RawDatagramSocket? _udpSocket;
  BonsoirBroadcast? _bonsoirBroadcast;
  BonsoirDiscovery? _bonsoirDiscovery;
  StreamSubscription<Map<dynamic, dynamic>>? _p2pEventSub;
  Timer? _beaconTimer;
  Timer? _keepAliveTimer;
  Timer? _heartbeatTimer;
  Timer? _autoReconnectTimer;
  int _beaconTickCount = 0;
  int _lastPresenceBroadcastMs = 0;
  int _lastUdpPresenceBroadcastMs = 0;
  int _lastCrowdPruneMs = 0;
  int _reconnectCursor = 0;
  String? _lastMdnsIp;
  String _localDeviceId = '';
  String? _activeWifiGroupOwnerUsername;
  bool _isWifiGroupOwner = false;
  String? _wifiDirectSsid;
  String? _wifiDirectPassphrase;
  String? _wifiDirectGwIp;
  int _lastGroupElectionMs = 0;
  bool _wifiAwareActive = false;
  String _blePhyLabel = 'Standard BLE';
  final Map<String, String> _peerElectionIds = {};
  final Map<String, int> _fullClusterGoExpiryMs = {};
  final Map<String, int> _lastPeerDbWriteMs = {};
  final Set<String> _inFlightTcpConnects = {};
  final Set<String> _inFlightTcpHosts = {};
  final Set<String> _seenGroupCallKeys = {};
  Timer? _peerListNotifyTimer;
  bool _peerListNotifyPending = false;
  final Map<String, int> _lastTcpAttemptMs = {};
  final Map<String, int> _lastUdpReplyMs = {};

  final Map<String, _SocketSession> _activeSockets = {};

  /// Locks each peer's fast Wi-Fi IP/port once seen on LAN so background BLE
  /// scans never overwrite an active Wi-Fi route.
  final Map<String, _LockedWifiTarget> _lockedWifiPeers = {};

  /// Tracks last heartbeat timestamp (`DateTime`) from any UDP beacon, BLE frame/adv,
  /// TCP message, ACK, or call signal.
  final Map<String, DateTime> _peerLastSeen = {};
  final Set<String> _markingOffline = {};

  /// Deduplicated by normalized username so each device/person renders as a single card.
  final Map<String, DiscoveredServicePeer> _discoveredPeers = {};
  final Map<String, double> _transferProgress = {};
  final Map<String, TransferProgressInfo> _transferDetails = {};
  final Set<String> _pausedTransferIds = {};
  final Set<String> _cancelledTransferIds = {};
  final Map<String, _IncomingVideoTransfer> _incomingVideoTransfers = {};
  final Set<String> _removedFriendIds = {};
  final Set<String> _blockedUsernames = {};
  final Set<String> _savedFriendUsernames = {};
  final List<String> _events = [];
  final Map<String, int> _typingExpiryMs = {};
  final Map<String, Timer> _typingExpiryTimers = {};
  final Map<String, int> _lastTypingSentMs = {};
  final Map<String, Timer> _pendingAckTimers = {};
  final Map<String, _PendingAckTrack> _pendingAckTracks = {};
  final Map<String, List<Completer<bool>>> _pendingRouteDiscoveries = {};
  final Map<String, Timer> _probeOfflineTimers = {};
  final Map<String, ({String? tcpLinkId, String? udpIp, int udpPort})>
      _incomingCallReplyRoutes = {};
  final Set<String> _peersWithPendingOutbox = {};
  bool _isFlushingOutbox = false;
  bool _outboxFlushQueued = false;
  final ListQueue<_QueuedRelayTask> _relayIngressQueue = ListQueue();
  final ListQueue<int> _relayDispatchTimestampsMs = ListQueue();
  Timer? _relayDrainTimer;
  bool _drainingRelayQueue = false;
  final math.Random _rand = math.Random();
  final Map<String, Timer> _probabilisticRelayTimers = {};

  // Distributed Load-Sharing, Battery Budget (12%/day), Cooldown, Thermal Guard & Legacy Booster
  bool _isDeviceScreenOn = true;
  StreamSubscription<bool>? _screenStateSub;
  double _dailyBatteryUsedPct = 0.0;
  String _dailyBatteryDateKey = '';
  int? _lastSampledBatteryPct;
  int _lastBatteryCheckMs = 0;
  bool _isLowBatteryBulkPaused = false;
  double _thermalTempC = 0.0;
  int _thermalStatus = 0;
  bool _isThermalThrottled = false;
  int _relayedMediaBytesInBurst = 0;
  int _mediaRelayCooldownUntilMs = 0;
  bool _legacyRangeBoosterSupported = false;
  Timer? _legacyBoosterTimer;
  Timer? _p2pReleaseTimer;
  int _boundTcpPort = meshTcpPort;
  int _boundUdpPort = meshUdpPort;
  bool _bleVoiceSendInFlight = false;
  bool _pauseDataMuleForVoiceCall = false;

  // Offline GPS Relay, Tactical Radar Pins & Emergency SOS State
  GpsFix? _latestOwnGps;
  GpsFix? _relayedPhoneGps;
  bool _desktopAnchorLocked = false;
  final GpsSmoothingFilter _ownGpsFilter = GpsSmoothingFilter();
  final Map<String, RadarPeerPin> _radarPeerPins = {};
  final Map<String, SosAlertInfo> _activeSosAlerts = {};
  Timer? _gpsSyncTimer;
  Timer? _sosBroadcastTimer;
  Timer? _wakeupWindowTimer;
  StreamSubscription<Map<dynamic, dynamic>>? _bleWakeupSub;
  final Set<String> _knownActiveNeighborIds = {};
  bool _isLowPowerStandby = false;
  bool _isInWakeupTransferWindow = false;
  bool _isBatteryRevertCheckRunning = false;
  bool _isSelfSosActive = false;
  String? _activeSelfSosAlertId;
  SosScope _activeSelfSosScope = SosScope.friendsOnly;

  LocalAccount? _account;
  UserMeshSettings _settings = const UserMeshSettings();
  String? _activeChatPeerId;
  bool _isRunning = false;
  bool _isAppForeground = true;
  bool _hotspotTaskRunning = false;
  bool _manualHotspotActive = false;
  bool _isConnectedToRegularWifi = false;
  bool _hasPendingDirectTransferRequest = false;
  int _packetsRelayed = 0;
  String? _localIp;
  Set<String> _localIps = {};
  String _statusBanner = 'Wi-Fi + BLE Mesh Idle';

  Function(String peerUsername)? onMessagesUpdated;
  Function()? onPeersUpdated;
  Function()? onGroupsUpdated;
  Function(String groupId)? onGroupDeleted;
  Function()? onStoriesUpdated;
  Function(SosAlertInfo alert)? onSosAlertReceived;
  Function(String senderUsername)? onSosStopReceived;
  Function(IncomingNotificationEvent event)? onIncomingMessageNotification;
  Function(int batteryPercent)? onBatteryAutoRevertRescueMode;

  WifiMeshEngine({required this.db, required this.voiceCallEngine}) {
    _bleService = BleMeshService(
      onTelemetry: (msg) {
        _appendEvent(msg);
        notifyListeners();
      },
      onPeerDiscovered: _onBlePeerDiscovered,
      onFrameReceived: _onBleFrameReceived,
      hasWifiRouteForPeer: _hasWifiRouteForPeer,
    );
    _internetSosBridge = InternetSosBridgeService(
      onRemoteSosPacket: (packet) => unawaited(_handleRemoteInternetSosPacket(packet)),
      onTelemetry: (msg) {
        _appendEvent(msg);
        notifyListeners();
      },
    );
    voiceCallEngine.onSendRoutedMediaFrame = (
      targetPeerUsername,
      callId,
      isVideoFrame,
      seq,
      payload,
    ) {
      unawaited(
        _sendRoutedCallMediaFrame(
          targetPeerUsername: targetPeerUsername,
          callId: callId,
          isVideoFrame: isVideoFrame,
          seq: seq,
          payload: payload,
        ),
      );
    };
    voiceCallEngine.onSendUdpDatagram = (datagram, targetIp, targetPort) {
      // Strictly reject MVC1 raw voice packets on the shared 45456 signaling socket.
      if (datagram.length >= 4 &&
          ByteData.sublistView(datagram, 0, 4).getUint32(0, Endian.big) ==
              0x4D564331) {
        return false;
      }
      final sock = _udpSocket;
      if (sock == null || !_isValidIpv4(targetIp)) return false;
      try {
        sock.send(
          datagram,
          InternetAddress(targetIp),
          targetPort > 0 ? targetPort : activeUdpPort,
        );
        return true;
      } catch (_) {
        return false;
      }
    };
    voiceCallEngine.onSendBleAudioFrame = null;
    voiceCallEngine.onCallActiveChanged = (isActive) {
      unawaited(_handleVoiceCallActiveChanged(isActive));
    };
  }

  Future<void> _handleVoiceCallActiveChanged(bool isActive) async {
    if (isActive) {
      if (_pauseDataMuleForVoiceCall) return;
      _pauseDataMuleForVoiceCall = true;
      _appendEvent(
        'Voice call active — paused Data-Mule transfers (discovery & heartbeats stay active)',
      );
      notifyListeners();
      return;
    }
    if (!_pauseDataMuleForVoiceCall) return;
    _pauseDataMuleForVoiceCall = false;
    if (_isRunning && !_isLowPowerStandby) {
      unawaited(_flushPendingOutbox());
      unawaited(_flushPendingRelayQueue());
    }
    _appendEvent(
      'Voice call ended — resumed Data-Mule transfers',
    );
    notifyListeners();
  }

  bool get isRunning => _isRunning;
  bool get hasTcpServerBound => _serverSocket != null;
  bool get hasUdpSocketBound => _udpSocket != null;
  int get activeTcpPort => _boundTcpPort;
  int get activeUdpPort => _boundUdpPort;
  bool hasBlePeer(String username) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty) return false;
    final devId = _bleService.deviceIdForUsername(norm) ??
        _discoveredPeers[norm]?.bleDeviceId;
    return devId != null && devId.isNotEmpty;
  }
  bool hasWifiOrUdpTarget(String username) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty) return false;
    if (_resolveLockedWifiIp(norm) != null) return true;
    final route = _router.getRoute(norm);
    return route != null && route.isWifiTransport;
  }
  bool get internetSosBridgeConnected => _internetSosBridge.isConnected;
  bool get isLowPowerStandby => _isLowPowerStandby;
  bool get isManualHotspotActive => _manualHotspotActive;
  bool get isConnectedToRegularWifi => _isConnectedToRegularWifi;
  bool get isDeviceScreenOn => _isDeviceScreenOn;
  int get effectiveRelayRateCapPerSec =>
      _isDeviceScreenOn ? maxScreenOnRelayPacketsPerSec : maxRelayPacketsPerSec;
  double get dailyBatteryUsedPct => _dailyBatteryUsedPct;
  bool get isBatteryBudgetExhausted =>
      _dailyBatteryUsedPct >= dailyBatteryBudgetLimitPct;
  bool get isLowBatteryBulkPaused => _isLowBatteryBulkPaused;
  double get thermalTempC => _thermalTempC;
  int get thermalStatus => _thermalStatus;
  bool get isThermalThrottled => _isThermalThrottled;
  bool get isDesktopAnchorLocked => _desktopAnchorLocked;
  bool get isMediaRelayCooldownActive =>
      DateTime.now().millisecondsSinceEpoch < _mediaRelayCooldownUntilMs;
  int get mediaRelayCooldownSecondsRemaining {
    final rem = _mediaRelayCooldownUntilMs - DateTime.now().millisecondsSinceEpoch;
    return rem > 0 ? (rem / 1000).ceil() : 0;
  }
  bool get legacyRangeBoosterActive =>
      _legacyRangeBoosterSupported && _isRunning && !_isLowPowerStandby;
  int get relayedMediaBurstMb =>
      (_relayedMediaBytesInBurst / (1024 * 1024)).floor();
  SosScope get activeSelfSosScope => _activeSelfSosScope;
  Set<String> get blockedUsernames => Set.unmodifiable(_blockedUsernames);
  bool isPeerBlocked(String username) =>
      _blockedUsernames.contains(username.trim().toLowerCase());
  int get packetsRelayed => _packetsRelayed;
  String? get localIp => _localIp;
  String get localDeviceId => _localDeviceId;
  String get blePhyLabel => _blePhyLabel;
  bool get wifiAwareActive => _wifiAwareActive;
  bool get isWifiGroupOwner => _isWifiGroupOwner;
  String get statusBanner => _statusBanner;
  GpsFix? get latestOwnGps => _latestOwnGps;
  GpsFix? get relayedPhoneGps => _relayedPhoneGps;
  bool get isSelfSosActive => _isSelfSosActive;
  int get activeMeshPeerCount =>
      math.max(_discoveredPeers.length, _router.allRoutes.length);
  int get adaptivePresenceIntervalSec {
    final n = activeMeshPeerCount;
    if (n <= 10) return 5;
    if (n <= 30) return 10;
    if (n <= 100) return 18;
    if (n <= 300) return 24;
    return 30;
  }
  int get adaptivePeerExpirySec =>
      activeMeshPeerCount > 30 ? (adaptivePresenceIntervalSec * 2 + 12) : 30;
  int get seenPacketCacheSize => _router.seenCacheSize;
  int get seenPacketCacheCapacity => _router.seenCacheCapacity;
  bool get isWifiClusterHost =>
      _isWifiGroupOwner ||
      _localIp == '10.42.0.1' ||
      _localIp == '192.168.43.1' ||
      _localIp == '192.168.49.1';
  int get connectedWifiClusterClientCount {
    if (!isWifiClusterHost) return 0;
    return _activeSockets.values
        .where((s) => !s.closed && s.remoteIp.isNotEmpty)
        .map((s) => s.remoteIp)
        .toSet()
        .length;
  }
  bool get isWifiClusterFull =>
      isWifiClusterHost && connectedWifiClusterClientCount >= maxClusterClients;
  String get clusterBridgeModeLabel {
    if (_wifiAwareActive && _bleService.hasOpenBleOnlyLink) {
      return 'BLE + Wi-Fi Aware Bridge';
    }
    if (_wifiAwareActive) return 'Wi-Fi Aware NAN Bridge';
    return 'BLE GATT / Coded PHY Bridge';
  }
  List<RadarPeerPin> get radarPeerPins =>
      _radarPeerPins.values.toList()
        ..sort((a, b) => b.lastSeenMs.compareTo(a.lastSeenMs));
  List<SosAlertInfo> get activeSosAlerts =>
      _activeSosAlerts.values.toList()
        ..sort((a, b) => b.timestampMs.compareTo(a.timestampMs));
  List<DiscoveredServicePeer> get discoveredPeers {
    final now = DateTime.now();
    final expiry = adaptivePeerExpirySec;
    return _discoveredPeers.values
        .where(
          (p) =>
              p.isOnline &&
              !isPeerBlocked(p.username) &&
              now.difference(p.lastSeen).inSeconds <= expiry,
        )
        .toList()
      ..sort(
        (a, b) => a.username
            .trim()
            .toLowerCase()
            .compareTo(b.username.trim().toLowerCase()),
      );
  }
  List<MeshRouteEntry> get activeRoutes => _router.allRoutes;
  int get queuedRelayCount => _relayIngressQueue.length;
  int get _effectiveOutgoingMaxHops =>
      _settings.hopLimit <= 0 ? MeshRouter.unlimitedHops : _settings.hopLimit;
  int get _effectiveHeavyMediaMaxHops => _settings.hopLimit <= 0
      ? MeshRouter.maxHeavyMediaHops
      : math.min(_settings.hopLimit, MeshRouter.maxHeavyMediaHops);

  MeshRouteEntry? getRouteForPeer(String username) => _router.getRoute(username);
  String? routeViaSummaryForPeer(String username) {
    final route = _router.getRoute(username);
    if (route == null) return null;
    return _formatFriendlyPathTrace(
          route.pathTrace,
          excludePeerId: username,
        ) ??
        route.formatPathSummary(localUsername: _account?.username);
  }

  String? _formatFriendlyPathTrace(
    List<String> traceIds, {
    String? excludePeerId,
  }) {
    final selfLower = _account?.username.trim().toLowerCase() ?? '';
    final exclLower = excludePeerId?.trim().toLowerCase() ?? '';
    final names = <String>[];
    for (final raw in traceIds) {
      final norm = raw.trim().toLowerCase();
      if (norm.isEmpty || norm == selfLower || norm == exclLower) continue;
      final label = _router.getRoute(norm)?.displayName ??
          _discoveredPeers[norm]?.displayName ??
          raw.trim();
      if (label.isNotEmpty && (names.isEmpty || names.last != label)) {
        names.add(label);
      }
    }
    return names.isEmpty ? null : names.join(' → ');
  }

  List<String> get recentEvents => List.unmodifiable(_events);
  double? transferProgressFor(String messageId) => _transferProgress[messageId];
  TransferProgressInfo? transferDetailsFor(String messageId) =>
      _transferDetails[messageId];

  void updateSavedFriends(Iterable<String> friendUsernames) {
    _savedFriendUsernames
      ..clear()
      ..addAll(
        friendUsernames
            .map((e) => e.trim().toLowerCase())
            .where((e) => e.isNotEmpty),
      );
  }

  Future<void> pauseTransfer(String messageId, String conversationKey) async {
    if (messageId.isEmpty) return;
    _pausedTransferIds.add(messageId);
    final inc = _incomingVideoTransfers[messageId];
    if (inc != null) {
      inc.isPaused = true;
      inc.currentSpeedBytesPerSec = 0.0;
    }
    final cur = _transferDetails[messageId];
    if (cur != null) {
      _transferDetails[messageId] =
          cur.copyWith(isPaused: true, speedBytesPerSec: 0.0);
    }
    notifyListeners();
    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.filePause,
      ackForPacketId: messageId,
      allowRelayQueue: false,
    );
  }

  Future<void> resumeTransfer(String messageId, String conversationKey) async {
    if (messageId.isEmpty) return;
    _pausedTransferIds.remove(messageId);
    final inc = _incomingVideoTransfers[messageId];
    if (inc != null) {
      inc.isPaused = false;
    }
    final cur = _transferDetails[messageId];
    if (cur != null) {
      _transferDetails[messageId] = cur.copyWith(isPaused: false);
    }
    notifyListeners();
    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.fileResume,
      ackForPacketId: messageId,
      allowRelayQueue: false,
    );
    final self = _account;
    if (self != null && inc == null) {
      final msg = await db.getMessageById(self.username, messageId);
      if (msg != null &&
          msg.isOutgoing &&
          msg.mediaLocalPath != null &&
          !_transferProgress.containsKey(messageId)) {
        final file = File(msg.mediaLocalPath!);
        if (await file.exists()) {
          final size = await file.length();
          final isGroup = conversationKey.startsWith('group:');
          final groupId = isGroup ? conversationKey.substring(6) : '';
          final group =
              isGroup ? await db.getGroup(self.username, groupId) : null;
          final targetPeers = isGroup
              ? (group?.members
                      .where((m) => m.toLowerCase() != self.username.toLowerCase())
                      .toList() ??
                  const <String>[])
              : <String>[conversationKey];
          for (final peerId in targetPeers) {
            unawaited(
              _streamVideoOverTcp(
                self: self,
                targetPeerId: peerId,
                messageId: messageId,
                localPath: msg.mediaLocalPath!,
                fileName: msg.content,
                fileSizeBytes: size,
                thumbnailBase64: '',
                timestamp: msg.timestamp,
                groupId: groupId,
                groupName: group?.groupName ?? '',
                isFile: msg.kind == MessageKind.file,
                selectedSegments: cur?.selectedSegments,
                replyToId: msg.replyToId,
                replyToSender: msg.replyToSender,
                replyToPreview: msg.replyToPreview,
              ),
            );
          }
        }
      }
    }
  }

  Future<void> cancelTransfer(String messageId, String conversationKey) async {
    if (messageId.isEmpty) return;
    _cancelledTransferIds.add(messageId);
    _pausedTransferIds.remove(messageId);
    _transferProgress.remove(messageId);
    final inc = _incomingVideoTransfers.remove(messageId);
    if (inc != null) {
      inc.isCancelled = true;
      try {
        await File(inc.ckptPath).writeAsString(
          jsonEncode({
            'messageId': messageId,
            'receivedChunks': inc.receivedChunks,
            'byteLength': inc.receivedBytes,
            'selectedSegments': inc.selectedSegments,
          }),
          flush: true,
        );
      } catch (_) {}
    }
    final cur = _transferDetails[messageId];
    if (cur != null) {
      _transferDetails[messageId] = cur.copyWith(
        isCancelled: true,
        isPaused: false,
        speedBytesPerSec: 0.0,
      );
    }
    notifyListeners();
    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.fileCancel,
      ackForPacketId: messageId,
      allowRelayQueue: false,
    );
  }

  void recalibrateDesktopAnchor() {
    _desktopAnchorLocked = false;
    _relayedPhoneGps = null;
    _appendEvent('Manual desktop radar recalibration requested — awaiting next high-precision GPS fix');
    notifyListeners();
  }

  bool isPeerTyping(String peerUsername) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final exp = _typingExpiryMs[peerUsername.trim().toLowerCase()];
    return exp != null && exp > now;
  }

  String? groupTypingSummary(String groupId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final prefix = 'group:$groupId|';
    final typers = <String>[];
    for (final e in _typingExpiryMs.entries) {
      if (e.key.startsWith(prefix) && e.value > now) {
        typers.add('@${e.key.substring(prefix.length)}');
      }
    }
    if (typers.isEmpty) return null;
    if (typers.length == 1) return '${typers.first} typing...';
    return '${typers.length} typing...';
  }

  List<String> groupTypingSenders(String groupId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final prefix = 'group:$groupId|';
    final typers = <String>[];
    for (final e in _typingExpiryMs.entries) {
      if (e.key.startsWith(prefix) && e.value > now) {
        typers.add(e.key.substring(prefix.length));
      }
    }
    return typers;
  }

  void _scheduleTypingExpiry(String key, int durationMs) {
    _typingExpiryTimers[key]?.cancel();
    _typingExpiryTimers[key] = Timer(Duration(milliseconds: durationMs), () {
      _typingExpiryTimers.remove(key);
      final exp = _typingExpiryMs[key];
      final now = DateTime.now().millisecondsSinceEpoch;
      if (exp != null && exp <= now) {
        _typingExpiryMs.remove(key);
        notifyListeners();
      }
    });
  }

  void _clearTypingForSender(String senderUsername, {String groupId = ''}) {
    final norm = senderUsername.trim().toLowerCase();
    if (norm.isEmpty) return;
    var removed = _typingExpiryMs.remove(norm) != null;
    _typingExpiryTimers.remove(norm)?.cancel();
    if (groupId.isNotEmpty) {
      final gKey = 'group:$groupId|$norm';
      if (_typingExpiryMs.remove(gKey) != null) removed = true;
      _typingExpiryTimers.remove(gKey)?.cancel();
    }
    if (removed) {
      notifyListeners();
    }
  }

  void setActiveChatPeer(String? username) {
    _activeChatPeerId = username;
    final norm = username?.trim().toLowerCase() ?? '';
    if (norm.isNotEmpty && _isRunning) {
      final lockedIp = _resolveLockedWifiIp(norm);
      if (lockedIp != null && _isValidIpv4(lockedIp)) {
        unawaited(_sendUdpBeaconToHost(lockedIp));
        if (!_hasLiveTcpSocketForPeer(norm)) {
          unawaited(_connectTcp(lockedIp, _lockedWifiPeers[norm]?.port ?? meshTcpPort));
        }
      }
      if (_peersWithPendingOutbox.contains(norm)) {
        unawaited(_flushPendingOutbox(onlyPeerId: norm));
      }
    }
  }

  Future<void> loadBlockedPeers(String ownerUsername) async {
    final blocked = await db.getBlockedPeers(ownerUsername);
    _blockedUsernames
      ..clear()
      ..addAll(blocked.map((e) => e.blockedUsername.trim().toLowerCase()));
    final peers = await db.getPeers(ownerUsername);
    _savedFriendUsernames
      ..clear()
      ..addAll(
        peers
            .where((p) => p.isFriend)
            .map((p) => p.username.trim().toLowerCase())
            .where((u) => u.isNotEmpty),
      );
  }

  Future<void> blockPeer(
    String username, {
    String displayName = '',
  }) async {
    final self = _account;
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty) return;
    _blockedUsernames.add(norm);
    _discoveredPeers.remove(norm);
    _lockedWifiPeers.remove(norm);
    _peerLastSeen.remove(norm);
    _activeSosAlerts.remove(norm);
    _radarPeerPins.remove(norm);
    final removedLinks = _router.unregisterPeer(norm);
    for (final linkId in removedLinks) {
      final session = _activeSockets.remove(linkId);
      if (session != null) {
        session.closed = true;
        try {
          session.socket.destroy();
        } catch (_) {}
      }
    }
    if (self != null) {
      await db.blockPeer(
        ownerUsername: self.username,
        blockedUsername: norm,
        displayName: displayName,
      );
    }
    _appendEvent('Blocked node @$norm — ignoring all packets & beacons');
    onPeersUpdated?.call();
    notifyListeners();
  }

  Future<void> unblockPeer(String username) async {
    final self = _account;
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty) return;
    _blockedUsernames.remove(norm);
    if (self != null) {
      await db.unblockPeer(
        ownerUsername: self.username,
        blockedUsername: norm,
      );
    }
    _appendEvent('Unblocked node @$norm');
    onPeersUpdated?.call();
    notifyListeners();
  }

  Future<MeshPacket> _signPacket(LocalAccount self, MeshPacket packet) async {
    if (self.signingPrivateKeyJson.isEmpty ||
        self.signingPublicKeyBase64.isEmpty) {
      return packet;
    }
    final payload = CryptoService.canonicalPacketSigningPayload(
      packetId: packet.packetId,
      typeName: packet.type.name,
      senderId: packet.senderId,
      senderName: packet.senderName,
      receiverId: packet.receiverId,
      groupId: packet.groupId,
      timestamp: packet.timestamp,
      encryptedPayload: packet.encryptedPayload,
      ackForPacketId: packet.ackForPacketId,
      metadataJson: packet.metadataJson,
    );
    final sig = await CryptoService.signEd25519(
      payload: payload,
      privateKeyJson: self.signingPrivateKeyJson,
    );
    if (sig.isEmpty) return packet;
    return packet.copyWith(
      senderSigningKey: self.signingPublicKeyBase64,
      signatureBase64: sig,
    );
  }

  static bool _isStrictSignedType(MeshPacketType type) {
    return type == MeshPacketType.text ||
        type == MeshPacketType.image ||
        type == MeshPacketType.voiceNote ||
        type == MeshPacketType.pollCreate ||
        type == MeshPacketType.pollVote ||
        type == MeshPacketType.groupMsg ||
        type == MeshPacketType.groupCreate ||
        type == MeshPacketType.sosAlert ||
        type == MeshPacketType.sosStop ||
        type == MeshPacketType.deleteMsg ||
        type == MeshPacketType.msgEdit ||
        type == MeshPacketType.msgReact ||
        type == MeshPacketType.msgPin ||
        type == MeshPacketType.storyPost;
  }

  Future<bool> _verifyIncomingPacketSignature(
    LocalAccount self,
    MeshPacket packet,
  ) async {
    final senderNorm = packet.senderId.trim().toLowerCase();
    if (senderNorm.isEmpty || senderNorm == self.username.toLowerCase()) {
      return false;
    }
    if (packet.type == MeshPacketType.heartbeat ||
        packet.type == MeshPacketType.voicePcm ||
        packet.type == MeshPacketType.videoFrame) {
      return true;
    }

    final existingPeer = await db.getPeer(self.username, packet.senderId);
    final pinnedKey = existingPeer?.signingPublicKeyBase64 ?? '';

    if (pinnedKey.isNotEmpty &&
        packet.senderSigningKey.isNotEmpty &&
        packet.senderSigningKey != pinnedKey) {
      _appendEvent(
        '🛑 Spoof attempt blocked from @$senderNorm (${packet.type.name} key mismatch)',
      );
      return false;
    }

    if (packet.signatureBase64.isEmpty) {
      if (pinnedKey.isNotEmpty && _isStrictSignedType(packet.type)) {
        _appendEvent(
          '🛑 Rejected unsigned ${packet.type.name} from pinned peer @$senderNorm',
        );
        return false;
      }
      return true;
    }

    final verifyKey =
        packet.senderSigningKey.isNotEmpty ? packet.senderSigningKey : pinnedKey;
    if (verifyKey.isEmpty) {
      _appendEvent(
        '🛑 Rejected signed ${packet.type.name} from @$senderNorm (missing signing public key)',
      );
      return false;
    }

    final payload = CryptoService.canonicalPacketSigningPayload(
      packetId: packet.packetId,
      typeName: packet.type.name,
      senderId: packet.senderId,
      senderName: packet.senderName,
      receiverId: packet.receiverId,
      groupId: packet.groupId,
      timestamp: packet.timestamp,
      encryptedPayload: packet.encryptedPayload,
      ackForPacketId: packet.ackForPacketId,
      metadataJson: packet.metadataJson,
    );
    final valid = await CryptoService.verifyEd25519(
      payload: payload,
      signatureBase64: packet.signatureBase64,
      publicKeyBase64: verifyKey,
    );
    if (!valid) {
      _appendEvent(
        '🛑 Tampered or forged ${packet.type.name} signature from @$senderNorm dropped',
      );
      return false;
    }

    if (existingPeer != null &&
        existingPeer.signingPublicKeyBase64.isEmpty &&
        verifyKey.isNotEmpty) {
      await db.upsertPeer(
        existingPeer.copyWith(signingPublicKeyBase64: verifyKey),
      );
    }
    return true;
  }

  Future<void> syncState({
    required LocalAccount? account,
    required UserMeshSettings settings,
    required bool isForeground,
  }) async {
    final prevAccount = _account;
    _account = account;
    _settings = settings;
    _isAppForeground = isForeground;

    if (account == null || !settings.meshEnabled) {
      await stopMesh();
      return;
    }

    if (prevAccount?.username != account.username) {
      await loadBlockedPeers(account.username);
    }

    if (!_isAppForeground && !settings.backgroundRunningEnabled) {
      await stopMesh();
      return;
    }

    final hasPerm = await PlatformBridge.hasWifiMeshPermissions();
    if (!hasPerm) {
      _statusBanner = 'Grant Wi-Fi / Location permissions to start discovery';
      notifyListeners();
      return;
    }

    if (!_isRunning) {
      await _startMesh(account);
    } else if (prevAccount?.displayName != account.displayName ||
        prevAccount?.avatarBase64 != account.avatarBase64) {
      await _broadcastHelloToAll();
      unawaited(
        _bleService.updateSelfProfile(
          displayName: account.displayName,
          avatarBase64: account.avatarBase64,
        ),
      );
    }

    _internetSosBridge.configure(
      enabled: settings.meshEnabled && settings.internetSosBridgeEnabled,
      localDeviceId: _localDeviceId.isNotEmpty ? _localDeviceId : account.username,
    );

    final shouldStandby = Platform.isAndroid &&
        !_isAppForeground &&
        !settings.disasterRescueModeEnabled &&
        !_isInWakeupTransferWindow &&
        !_isSelfSosActive;

    if (shouldStandby) {
      await _enterLowPowerStandby();
    } else {
      await _exitLowPowerStandby(account);
    }

    if (Platform.isAndroid) {
      if (settings.backgroundRunningEnabled) {
        await PlatformBridge.startForegroundMesh(
          peerCount: _router.directLinks.length,
          relayedCount: _packetsRelayed,
          extenderOn: settings.meshExtenderEnabled,
          rescueMode: settings.disasterRescueModeEnabled,
        );
      } else {
        await PlatformBridge.stopForegroundMesh();
        await PlatformBridge.unregisterBleWakeupFilter();
      }
    }
  }

  Future<void> _ensureLocalDeviceId() async {
    if (_localDeviceId.isNotEmpty) return;
    final stored = await db.getSetting('local_device_id');
    if (stored != null && stored.trim().isNotEmpty) {
      _localDeviceId = stored.trim();
      return;
    }
    _localDeviceId =
        const Uuid().v4().replaceAll('-', '').substring(0, 16).toUpperCase();
    await db.setSetting('local_device_id', _localDeviceId);
  }

  Future<void> _startMesh(LocalAccount account) async {
    _isRunning = true;
    await loadBlockedPeers(account.username);
    await _ensureLocalDeviceId();
    await _refreshLocalIps();
    final onRegularWifi = await _hasExistingWifiNetwork();
    _statusBanner = Platform.isAndroid
        ? (onRegularWifi
            ? 'Wi-Fi LAN + BLE Mesh Active'
            : 'Android Wi-Fi + BLE GATT Mesh Active')
        : 'Desktop BLE GATT + Wi-Fi mDNS Mesh Active';

    if (Platform.isAndroid) {
      await PlatformBridge.handoverBackgroundSocketsToFlutter();
    }
    await _startTcpServer();
    await _startUdpBeaconListener();
    await _startMdns(account);
    unawaited(
      _bleService.start(
        username: account.username,
        displayName: account.displayName,
        publicKeyBase64: account.publicKeyBase64,
        avatarBase64: account.avatarBase64,
        localDeviceId: _localDeviceId,
        wifiIp: _localIp,
        wifiIps: _localIps.toList(),
      ),
    );

    if (Platform.isAndroid) {
      await PlatformBridge.acquireMulticastLock();
      await PlatformBridge.initWifiP2p();
      final fp = await CryptoService.fingerprintOf(account.publicKeyBase64);
      await PlatformBridge.advertiseDnsSd(
        username: account.username,
        displayName: account.displayName,
        fingerprint: fp,
        port: activeTcpPort,
      );
      await PlatformBridge.discoverDnsSd();
      _p2pEventSub?.cancel();
      _p2pEventSub = PlatformBridge.wifiEventsStream().listen(_onAndroidP2pEvent);
      _bleWakeupSub?.cancel();
      _bleWakeupSub =
          PlatformBridge.bleWakeupEventsStream().listen(_onHardwareBleWakeupEvent);
      await PlatformBridge.unregisterBleWakeupFilter();

      final caps = await PlatformBridge.getBlePhyCapabilities();
      final codedRes = await PlatformBridge.startCodedPhyMesh(account.username);
      final codedStarted = codedRes['codedPhy'] == true && codedRes['started'] == true;
      final codedSupported = caps['codedPhySupported'] == true;
      if (codedStarted) {
        _blePhyLabel = 'BT 5 Coded PHY (S=8, TX_HIGH)';
        _legacyRangeBoosterSupported = false;
        _appendEvent('BLE 5 Long-Range Coded PHY active');
      } else {
        _blePhyLabel = (caps['activePhy'] as String?) ?? 'BLE 1M';
        _legacyRangeBoosterSupported = !codedSupported;
        if (_legacyRangeBoosterSupported) {
          _appendEvent('Legacy BT PHY detected — Wi-Fi Direct 100m+ Range Booster active (2.5s pulse / 20s)');
        }
      }

      _isDeviceScreenOn = await PlatformBridge.isScreenOn();
      _screenStateSub?.cancel();
      _screenStateSub = PlatformBridge.screenStateStream().listen((isOn) {
        if (_isDeviceScreenOn != isOn) {
          _isDeviceScreenOn = isOn;
          notifyListeners();
        }
      });

      final awareRes = await PlatformBridge.startWifiAware(
        username: account.username,
        port: activeTcpPort,
      );
      _wifiAwareActive = awareRes['started'] == true;
      if (_wifiAwareActive) {
        _appendEvent('Wi-Fi Aware (NAN) mesh service active');
      }
    }

    await _loadDailyBatteryBudget();

    _peersWithPendingOutbox
      ..clear()
      ..addAll(await db.getAllPendingPeerUsernames(account.username));

    _isLowPowerStandby = false;
    _startPeriodicMeshTimers();

    await _sendUdpPresenceBeacon();
    unawaited(_probeSubnetGatewaysTcp());
    unawaited(reconnectSavedFriendsBurst());
    unawaited(_flushPendingOutbox());
    unawaited(_flushPendingRelayQueue());

    _appendEvent(
      'Mesh Node started (@${account.username} • ID $_localDeviceId) • $_localIp:$activeTcpPort (UDP $activeUdpPort)',
    );
    notifyListeners();
  }

  void _startPeriodicMeshTimers() {
    if (!_isRunning) return;
    _beaconTimer?.cancel();
    _beaconTickCount = 0;
    _beaconTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      _beaconTickCount++;
      await _ensurePersistentListenersAlive();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final udpIntervalMs =
          activeMeshPeerCount > 30 ? adaptivePresenceIntervalSec * 1000 : 3000;
      if (nowMs - _lastUdpPresenceBroadcastMs >= udpIntervalMs) {
        _lastUdpPresenceBroadcastMs = nowMs;
        await _sendUdpPresenceBeacon();
      }
      unawaited(_probeSubnetGatewaysTcp());
      if (Platform.isAndroid) {
        await PlatformBridge.discoverDnsSd();
      }
    });
    _keepAliveTimer?.cancel();
    _keepAliveTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_isRunning || _isLowPowerStandby) return;
      _runTwoSecondKeepAliveTick();
    });
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_checkPeerHeartbeats()),
    );
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_runZeroScanAutoReconnectTick()),
    );
    _gpsSyncTimer?.cancel();
    _gpsSyncTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(syncOwnGpsToMesh()),
    );
    _legacyBoosterTimer?.cancel();
    _legacyBoosterTimer = null;
    if (Platform.isAndroid && _legacyRangeBoosterSupported) {
      _legacyBoosterTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) {
          if (!_isRunning ||
              _isLowPowerStandby ||
              _transferProgress.isNotEmpty ||
              _hotspotTaskRunning) {
            return;
          }
          unawaited(
            PlatformBridge.triggerWifiDirectDiscoveryPulse(durationMs: 2500),
          );
        },
      );
    }
  }

  void _runTwoSecondKeepAliveTick() {
    _sendTcpHeartbeatToAll();
    // Pin locked Wi-Fi sockets warm: send targeted 2s UDP keep-alive + silently
    // heal TCP if a locked peer lost its socket.
    for (final entry in _lockedWifiPeers.entries.toList()) {
      final peerId = entry.key;
      final target = entry.value;
      unawaited(_sendUdpBeaconToHost(target.ip));
      if (!_hasLiveTcpSocketForIp(target.ip)) {
        unawaited(_connectTcp(target.ip, target.port));
      } else {
        _recordPeerHeartbeat(peerId, wifiIp: target.ip);
      }
    }
    if (_peersWithPendingOutbox.isNotEmpty) {
      unawaited(_flushPendingOutbox());
    }
  }

  Future<void> _enterLowPowerStandby() async {
    if (!Platform.isAndroid || !_isRunning || _isLowPowerStandby) return;
    _isLowPowerStandby = true;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = null;
    _gpsSyncTimer?.cancel();
    _gpsSyncTimer = null;
    _legacyBoosterTimer?.cancel();
    _legacyBoosterTimer = null;

    await _bleService.enterStandby();
    await PlatformBridge.stopCodedPhyMesh();
    final armed = await PlatformBridge.registerBleWakeupFilter();
    _statusBanner = armed
        ? 'BLE Hardware Wakeup Standby (<2–4%/day)'
        : 'Low-Power Background Standby';
    _appendEvent('Entered Normal Everyday Low-Power Standby (BLE HW Filter: $armed)');
    notifyListeners();
  }

  Future<void> _exitLowPowerStandby(LocalAccount account) async {
    if (!_isRunning || !_isLowPowerStandby) return;
    _isLowPowerStandby = false;
    await PlatformBridge.unregisterBleWakeupFilter();
    await _ensurePersistentListenersAlive();
    _startPeriodicMeshTimers();
    unawaited(_bleService.resumeActive());
    if (Platform.isAndroid) {
      unawaited(PlatformBridge.startCodedPhyMesh(account.username));
    }
    final onRegularWifi = await _hasExistingWifiNetwork();
    _statusBanner = Platform.isAndroid
        ? (_settings.disasterRescueModeEnabled
            ? 'Disaster Active Rescue Relay Mode'
            : (onRegularWifi
                ? 'Wi-Fi LAN + BLE Mesh Active'
                : 'Android Wi-Fi + BLE GATT Mesh Active'))
        : 'Desktop BLE GATT + Wi-Fi mDNS Mesh Active';
    unawaited(_sendUdpPresenceBeacon());
    unawaited(_probeSubnetGatewaysTcp());
    unawaited(reconnectSavedFriendsBurst());
    unawaited(_flushPendingOutbox());
    unawaited(_flushPendingRelayQueue());
    notifyListeners();
  }

  void _onHardwareBleWakeupEvent(Map<dynamic, dynamic> event) {
    final account = _account;
    if (account == null || !_isRunning) return;
    final kind = (event['kind'] as String? ?? 'chat').toUpperCase();
    final peerTag = (event['peerTag'] as String? ?? '').trim();
    _appendEvent(
      'Hardware BLE Wakeup ($kind${peerTag.isNotEmpty ? " from @$peerTag" : ""}) -> waking transport',
    );
    unawaited(_wakeForTransferWindow(account, kind: kind));
  }

  Future<void> _wakeForTransferWindow(
    LocalAccount account, {
    required String kind,
  }) async {
    _isInWakeupTransferWindow = true;
    await _exitLowPowerStandby(account);
    _wakeupWindowTimer?.cancel();
    _wakeupWindowTimer = Timer(const Duration(seconds: 25), () async {
      _wakeupWindowTimer = null;
      _isInWakeupTransferWindow = false;
      if (_isRunning &&
          Platform.isAndroid &&
          !_isAppForeground &&
          !_settings.disasterRescueModeEnabled &&
          !_isSelfSosActive) {
        await _enterLowPowerStandby();
      }
    });
  }

  void _emitWakeupPulseForFlag(int flag, {int durationMs = 4500}) {
    final self = _account;
    if (!Platform.isAndroid || self == null) return;
    unawaited(
      PlatformBridge.emitBleWakeupPulse(
        username: self.username,
        flag: flag,
        durationMs: durationMs,
      ),
    );
  }

  void _notifyNeighborInRange(String username, {bool forceFlush = false}) {
    final self = _account;
    if (self == null || !_isRunning) return;
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty ||
        norm == self.username.toLowerCase() ||
        isPeerBlocked(norm)) {
      return;
    }
    final isNewlyInRange = _knownActiveNeighborIds.add(norm);
    if ((isNewlyInRange || forceFlush) && !_pauseDataMuleForVoiceCall) {
      _appendEvent('Data-Mule range sync triggered for @$norm');
      unawaited(_flushPendingOutbox());
      unawaited(_flushPendingRelayQueue());
    }
  }

  Future<void> _ensurePersistentListenersAlive() async {
    if (Platform.isAndroid && (_serverSocket == null || _udpSocket == null)) {
      await PlatformBridge.handoverBackgroundSocketsToFlutter();
    }
    if (_serverSocket == null) {
      await _startTcpServer();
    }
    if (_udpSocket == null) {
      await _startUdpBeaconListener();
    }
  }

  Future<void> stopMesh() async {
    final self = _account;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = null;
    _gpsSyncTimer?.cancel();
    _gpsSyncTimer = null;
    _legacyBoosterTimer?.cancel();
    _legacyBoosterTimer = null;
    _p2pReleaseTimer?.cancel();
    _p2pReleaseTimer = null;
    _sosBroadcastTimer?.cancel();
    _sosBroadcastTimer = null;
    _wakeupWindowTimer?.cancel();
    _wakeupWindowTimer = null;
    _peerListNotifyTimer?.cancel();
    _peerListNotifyTimer = null;
    _peerListNotifyPending = false;
    _inFlightTcpHosts.clear();
    _seenGroupCallKeys.clear();
    for (final t in _probabilisticRelayTimers.values) {
      t.cancel();
    }
    _probabilisticRelayTimers.clear();
    _relayedMediaBytesInBurst = 0;
    _mediaRelayCooldownUntilMs = 0;
    _isInWakeupTransferWindow = false;
    _isLowPowerStandby = false;
    _isSelfSosActive = false;
    _activeSelfSosAlertId = null;
    _activeSosAlerts.clear();
    _radarPeerPins.clear();
    _knownActiveNeighborIds.clear();
    _incomingCallReplyRoutes.clear();
    _peersWithPendingOutbox.clear();
    _isFlushingOutbox = false;
    _outboxFlushQueued = false;
    await _p2pEventSub?.cancel();
    _p2pEventSub = null;
    await _bleWakeupSub?.cancel();
    _bleWakeupSub = null;
    await _screenStateSub?.cancel();
    _screenStateSub = null;
    unawaited(_internetSosBridge.disconnect());

    if (self != null) {
      await _broadcastPeerOfflineGoodbye(self);
    }

    await _bleService.stop();

    try {
      await _bonsoirBroadcast?.stop();
    } catch (_) {}
    try {
      await _bonsoirDiscovery?.stop();
    } catch (_) {}
    _bonsoirBroadcast = null;
    _bonsoirDiscovery = null;
    _lastMdnsIp = null;

    for (final session in _activeSockets.values) {
      session.closed = true;
      try {
        session.socket.destroy();
      } catch (_) {}
    }
    _activeSockets.clear();
    _lockedWifiPeers.clear();
    _peerLastSeen.clear();
    _discoveredPeers.clear();
    _peerElectionIds.clear();
    _fullClusterGoExpiryMs.clear();
    _lastPeerDbWriteMs.clear();
    _transferProgress.clear();
    _incomingVideoTransfers.clear();
    _isWifiGroupOwner = false;
    _manualHotspotActive = false;
    _isConnectedToRegularWifi = false;
    _hasPendingDirectTransferRequest = false;
    _activeWifiGroupOwnerUsername = null;
    _wifiDirectSsid = null;
    _wifiDirectPassphrase = null;
    _wifiDirectGwIp = null;
    _wifiAwareActive = false;
    for (final t in _typingExpiryTimers.values) {
      t.cancel();
    }
    _typingExpiryTimers.clear();
    _typingExpiryMs.clear();
    for (final t in _pendingAckTimers.values) {
      t.cancel();
    }
    _pendingAckTimers.clear();
    _pendingAckTracks.clear();
    for (final t in _probeOfflineTimers.values) {
      t.cancel();
    }
    _probeOfflineTimers.clear();
    for (final waiters in _pendingRouteDiscoveries.values) {
      for (final c in waiters) {
        if (!c.isCompleted) c.complete(false);
      }
    }
    _pendingRouteDiscoveries.clear();
    _relayDrainTimer?.cancel();
    _relayDrainTimer = null;
    _relayIngressQueue.clear();
    _relayDispatchTimestampsMs.clear();
    _drainingRelayQueue = false;
    _router.clear();

    try {
      await _serverSocket?.close();
    } catch (_) {}
    _serverSocket = null;

    try {
      _udpSocket?.close();
    } catch (_) {}
    _udpSocket = null;

    if (Platform.isAndroid) {
      await PlatformBridge.unregisterBleWakeupFilter();
      await PlatformBridge.stopBleWakeupPulse();
      await PlatformBridge.stopCodedPhyMesh();
      await PlatformBridge.stopWifiAware();
      await PlatformBridge.removeWifiDirectGroup();
      await PlatformBridge.releaseMulticastLock();
      await PlatformBridge.stopWifiP2p();
      if (self != null && _settings.backgroundRunningEnabled) {
        await PlatformBridge.notifyFlutterNetworkStopped();
      } else {
        await PlatformBridge.stopForegroundMesh();
      }
    }

    if (self != null) {
      await db.markAllPeersOffline(self.username);
      onPeersUpdated?.call();
    }

    _isRunning = false;
    _statusBanner = 'Wi-Fi + BLE Mesh Stopped';
    notifyListeners();
  }

  Future<void> manualScanBurst({bool userInitiated = false}) async {
    final self = _account;
    if (self == null) return;
    await _ensureLocalDeviceId();
    _localIp = await _findLocalWifiIp();
    await _ensurePersistentListenersAlive();
    final hasExistingWifi = await _hasExistingWifiNetwork();
    _appendEvent(
      hasExistingWifi
          ? 'Silent LAN scan on existing Wi-Fi ($_localIp) + BLE (internet untouched)'
          : 'Mesh scan triggered (BLE + Wi-Fi mDNS / UDP discovery)',
    );
    notifyListeners();

    unawaited(
      _bleService.start(
        username: self.username,
        displayName: self.displayName,
        publicKeyBase64: self.publicKeyBase64,
        avatarBase64: self.avatarBase64,
        localDeviceId: _localDeviceId,
        wifiIp: _localIp,
        wifiIps: _localIps.toList(),
        forceLinuxBtEnable: userInitiated,
      ),
    );
    await _sendUdpPresenceBeacon();
    unawaited(_probeSubnetGatewaysTcp());

    if (Platform.isAndroid) {
      await PlatformBridge.discoverDnsSd();
      // Never switch off an active regular Wi-Fi router/hotspot unless user
      // explicitly started Offline Hotspot or is in an active SOS off-grid.
      if (!hasExistingWifi && (_manualHotspotActive || _isSelfSosActive)) {
        unawaited(_scanAndAutoConnectMeshHotspot());
      }
    } else if (Platform.isLinux && !hasExistingWifi && _manualHotspotActive) {
      unawaited(_startLinuxHotspotWithTelemetry());
    }
    notifyListeners();
  }

  Future<void> _runZeroScanAutoReconnectTick() async {
    final self = _account;
    if (!_isRunning || self == null) return;
    await _refreshLocalIps();
    await _ensurePersistentListenersAlive();
    unawaited(_bleService.ensureScanningAlive());

    final nowMs = DateTime.now().millisecondsSinceEpoch;

    // Auto-reconnect saved friends silently (capped to max 8 per tick to avoid storms).
    final savedFriends = (await db.getPeers(self.username))
        .where((p) => p.isFriend && !p.isActiveOnline)
        .toList();
    if (savedFriends.isNotEmpty) {
      const maxPerTick = 8;
      final start = _reconnectCursor % savedFriends.length;
      final batchCount = math.min(maxPerTick, savedFriends.length);
      for (var i = 0; i < batchCount; i++) {
        final friend = savedFriends[(start + i) % savedFriends.length];
        final disc = _discoveredPeers[friend.username.toLowerCase()];
        final bleId = _bleService.deviceIdForUsername(friend.username) ??
            friend.effectiveBleDeviceId;
        final hasCachedIp = friend.effectiveWifiIp != null &&
            _isValidIpv4(friend.effectiveWifiIp);
        if (disc != null || bleId != null || hasCachedIp) {
          unawaited(
            ensureFriendConnected(
              friend,
              triggerDiscoveryIfUnreachable: false,
            ),
          );
        }
      }
      _reconnectCursor = (start + batchCount) % savedFriends.length;
    }

    // Adaptive PRESENCE throttling: scale from 5s up to 30s when >30 peers detected.
    if (nowMs - _lastPresenceBroadcastMs >= adaptivePresenceIntervalSec * 1000) {
      _lastPresenceBroadcastMs = nowMs;
      await _broadcastMultiHopPresence(self);
    }

    // Periodically prune stale unverified crowd peers in SQLite (keeps DB lean at 1000+ nodes).
    if (nowMs - _lastCrowdPruneMs >= 5 * 60 * 1000) {
      _lastCrowdPruneMs = nowMs;
      unawaited(db.pruneStaleCrowdPeers(self.username));
    }

    if (Platform.isAndroid) {
      if (!_isBatteryRevertCheckRunning) {
        _isBatteryRevertCheckRunning = true;
        unawaited(() async {
          try {
            final status = await _evaluateRelayBudgetAndBattery(forceRefresh: true);
            if (_settings.disasterRescueModeEnabled && status.lowBatteryPaused) {
              _appendEvent(
                'Battery <${_settings.autoPauseBatteryPercent}% — auto-reverting Rescue Mode to Normal Low-Power Mode & pausing bulk media relay',
              );
              onBatteryAutoRevertRescueMode?.call(_lastSampledBatteryPct ?? 19);
            }
          } finally {
            _isBatteryRevertCheckRunning = false;
          }
        }());
      }
    }

    await _flushPendingOutbox();
    await _flushPendingRelayQueue();
  }

  String _todayBudgetDateKey() {
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _loadDailyBatteryBudget() async {
    final today = _todayBudgetDateKey();
    final savedDate = await db.getSetting('mesh_budget_date');
    if (savedDate == today) {
      final rawPct = await db.getSetting('mesh_budget_used_pct');
      _dailyBatteryDateKey = today;
      _dailyBatteryUsedPct = double.tryParse(rawPct ?? '') ?? 0.0;
    } else {
      _dailyBatteryDateKey = today;
      _dailyBatteryUsedPct = 0.0;
      await db.setSetting('mesh_budget_date', today);
      await db.setSetting('mesh_budget_used_pct', '0.0');
    }
  }

  Future<({bool canRelay, bool allowBulkMedia, bool lowBatteryPaused})>
      _evaluateRelayBudgetAndBattery({bool forceRefresh = false}) async {
    if (!Platform.isAndroid) {
      return (canRelay: true, allowBulkMedia: true, lowBatteryPaused: false);
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final today = _todayBudgetDateKey();
    if (_dailyBatteryDateKey != today) {
      _dailyBatteryDateKey = today;
      _dailyBatteryUsedPct = 0.0;
      unawaited(db.setSetting('mesh_budget_date', today));
      unawaited(db.setSetting('mesh_budget_used_pct', '0.0'));
    }

    if (forceRefresh || nowMs - _lastBatteryCheckMs >= 5000) {
      _lastBatteryCheckMs = nowMs;
      final telem = await PlatformBridge.getBatteryTelemetry();
      final pct = (telem['batteryPercent'] as num?)?.toInt() ?? 100;
      final charging = telem['isCharging'] as bool? ?? false;
      final tempC = (telem['temperatureC'] as num?)?.toDouble() ?? 0.0;
      final tStatus = (telem['thermalStatus'] as num?)?.toInt() ?? 0;
      final isHot = (telem['isThermalHot'] as bool?) ?? false;
      final prevHot = _isThermalThrottled;
      _thermalTempC = tempC;
      _thermalStatus = tStatus;
      _isThermalThrottled = isHot || tempC >= 41.0 || tStatus >= 2;
      if (_isThermalThrottled && !prevHot) {
        _appendEvent(
          '🌡️ Thermal Cooling Guard (${tempC.toStringAsFixed(1)}°C): pausing bulk file relay, keeping chats & SOS active',
        );
      } else if (!_isThermalThrottled && prevHot) {
        _appendEvent('❄️ Device cooled (${tempC.toStringAsFixed(1)}°C) — bulk relay resumed');
      }
      if (charging) {
        _lastSampledBatteryPct = null;
        _isLowBatteryBulkPaused = false;
      } else {
        if (_lastSampledBatteryPct != null && pct < _lastSampledBatteryPct!) {
          final delta = (_lastSampledBatteryPct! - pct).toDouble();
          if (delta > 0 && delta <= 25.0) {
            _dailyBatteryUsedPct = (_dailyBatteryUsedPct + delta).clamp(0.0, 100.0);
            unawaited(
              db.setSetting(
                'mesh_budget_used_pct',
                _dailyBatteryUsedPct.toStringAsFixed(1),
              ),
            );
          }
        }
        _lastSampledBatteryPct = pct;
        _isLowBatteryBulkPaused =
            pct > 0 && pct < _settings.autoPauseBatteryPercent;
      }
    }

    final inCooldown = nowMs < _mediaRelayCooldownUntilMs;
    final budgetExhausted =
        _lastSampledBatteryPct != null && _dailyBatteryUsedPct >= dailyBatteryBudgetLimitPct;
    final canRelay = !budgetExhausted;
    final allowBulkMedia =
        canRelay && !_isLowBatteryBulkPaused && !_isThermalThrottled && !inCooldown;
    return (
      canRelay: canRelay,
      allowBulkMedia: allowBulkMedia,
      lowBatteryPaused: _isLowBatteryBulkPaused,
    );
  }

  void _scheduleP2pTransferRelease() {
    if (!Platform.isAndroid || _manualHotspotActive || _isSelfSosActive) return;
    _hasPendingDirectTransferRequest = false;
    _p2pReleaseTimer?.cancel();
    _p2pReleaseTimer = Timer(const Duration(milliseconds: 1500), () async {
      _p2pReleaseTimer = null;
      if (!_isRunning || _manualHotspotActive || _isSelfSosActive) return;
      if (_transferProgress.isNotEmpty) return;
      await PlatformBridge.releaseP2pTransferSession();
      _isWifiGroupOwner = false;
      _activeWifiGroupOwnerUsername = null;
      _wifiDirectSsid = null;
      _wifiDirectPassphrase = null;
      _wifiDirectGwIp = null;
      unawaited(_rebindDiscoveryAfterNetworkChange(reason: 'Post-transfer internet restore'));
    });
  }

  Future<void> _broadcastMultiHopPresence(LocalAccount self) async {
    final sortedRoutes = _router.allRoutes
        .where(
          (r) =>
              r.peerId != self.username &&
              (_settings.hopLimit <= 0 || r.hopCount < _settings.hopLimit),
        )
        .toList()
      ..sort((a, b) {
        final hop = a.hopCount.compareTo(b.hopCount);
        if (hop != 0) return hop;
        final wifi =
            (b.isWifiTransport ? 1 : 0).compareTo(a.isWifiTransport ? 1 : 0);
        if (wifi != 0) return wifi;
        return b.rssiDbm.compareTo(a.rssiDbm);
      });
    final cappedRoutes =
        sortedRoutes.length > 40 ? sortedRoutes.sublist(0, 40) : sortedRoutes;
    final omitRouteAvatars = cappedRoutes.length > 15;
    final advRoutes = cappedRoutes
        .map(
          (r) => RouteAdvertisement(
            peerId: r.peerId,
            displayName: r.displayName,
            publicKeyBase64: r.publicKeyBase64,
            avatarBase64: omitRouteAvatars ? '' : r.avatarBase64,
            hopsAway: r.hopCount,
            viaNodeName: self.displayName,
            ipAddress: r.ipAddress,
            rssiDbm: r.rssiDbm,
            isWifiTransport: r.isWifiTransport,
            pathTrace: r.pathTrace,
          ),
        )
        .toList();

    final presence = await _signPacket(
      self,
      MeshPacket(
        type: MeshPacketType.presence,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        senderSigningKey: self.signingPublicKeyBase64,
        senderAvatarBase64: activeMeshPeerCount > 30 ? '' : self.avatarBase64,
        receiverId: MeshPacket.broadcastTarget,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        pathTrace: [self.username],
        senderIp: _localIp,
        senderTcpPort: activeTcpPort,
        senderUdpPort: activeUdpPort,
        senderDeviceId: _localDeviceId,
        metadataJson: jsonEncode({
          'myIp': _localIp ?? '',
          'tcpPort': activeTcpPort,
          'udpPort': activeUdpPort,
          'shortTag': self.shortTag,
        }),
        routes: advRoutes,
      ),
    );
    _router.markPacketSeenLocally(presence.packetId);
    final tcpBytes = presence.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, tcpBytes);
    }
    unawaited(
      _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': presence.toJson(),
      }),
    );

    // If this device is a Wi-Fi Direct Group Owner, broadcast credentials + cluster load
    if (_isWifiGroupOwner &&
        _wifiDirectSsid != null &&
        _wifiDirectSsid!.isNotEmpty) {
      unawaited(
        _bleService.broadcastRawFrameToBleOnlyPeers(
          {
            't': 'wifi_cred',
            'u': self.username,
            'did': _localDeviceId,
            'ssid': _wifiDirectSsid,
            'pwd': _wifiDirectPassphrase ?? '',
            'gw': _wifiDirectGwIp ?? '192.168.49.1',
            'clients': connectedWifiClusterClientCount,
            'max': maxClusterClients,
            'full': isWifiClusterFull,
          },
          includeWifiPeers: true,
        ),
      );
    }
  }

  Future<String> _detectLinuxWifiInterface() async {
    try {
      final res = await Process.run('nmcli', ['-t', '-f', 'DEVICE,TYPE', 'device'])
          .timeout(const Duration(seconds: 3));
      if (res.exitCode == 0) {
        final lines = res.stdout.toString().split('\n');
        for (final line in lines) {
          final parts = line.trim().split(':');
          if (parts.length >= 2 && parts[1].trim() == 'wifi' && parts[0].trim().isNotEmpty) {
            return parts[0].trim();
          }
        }
      }
    } catch (_) {}
    return 'wlan0';
  }

  Future<bool> _hasExistingWifiNetwork() async {
    await _refreshLocalIps();
    if (Platform.isAndroid) {
      final status = await PlatformBridge.getWifiConnectionStatus();
      final hasRegular = status['hasRegularWifi'] as bool? ?? false;
      final hasAny = status['hasAnyWifiConnection'] as bool? ?? false;
      _isConnectedToRegularWifi = hasRegular;
      if (hasRegular) return true;
      if (hasAny && !_isWifiGroupOwner && !_manualHotspotActive) {
        return true;
      }
      return _localIp != null &&
          !_localIp!.startsWith('10.42.0.') &&
          !_localIp!.startsWith('192.168.49.') &&
          !_isWifiGroupOwner;
    }
    final onLan = _localIp != null &&
        !_localIp!.startsWith('10.42.0.') &&
        !_isWifiGroupOwner &&
        !_manualHotspotActive;
    _isConnectedToRegularWifi = onLan;
    return onLan;
  }

  Future<void> startManualOfflineHotspot() async {
    final self = _account;
    if (self == null) return;
    if (!_isRunning) {
      await _startMesh(self);
    }
    _manualHotspotActive = true;
    await _ensureLocalDeviceId();
    if (Platform.isLinux) {
      await _startLinuxHotspotWithTelemetry();
      _statusBanner = 'Offline Hotspot Active';
      notifyListeners();
      return;
    }
    if (Platform.isAndroid) {
      _appendEvent('Starting manual Offline Hotspot / Wi-Fi Direct group...');
      notifyListeners();
      final res = await PlatformBridge.createWifiDirectGroup();
      final ssid = res['ssid'] as String? ?? '';
      final pwd = res['passphrase'] as String? ?? '';
      final gwIp = res['ip'] as String? ?? '192.168.49.1';
      if (ssid.isNotEmpty) {
        _isWifiGroupOwner = true;
        _activeWifiGroupOwnerUsername = self.username;
        _wifiDirectSsid = ssid;
        _wifiDirectPassphrase = pwd;
        _wifiDirectGwIp = gwIp;
        await _bleService.broadcastRawFrameToBleOnlyPeers(
          {
            't': 'wifi_cred',
            'u': self.username,
            'did': _localDeviceId,
            'ssid': ssid,
            'pwd': pwd,
            'gw': gwIp,
            'clients': connectedWifiClusterClientCount,
            'max': maxClusterClients,
            'full': isWifiClusterFull,
          },
          includeWifiPeers: true,
        );
      }
      await _rebindDiscoveryAfterNetworkChange(reason: 'Manual Offline Hotspot');
      _statusBanner = 'Offline Hotspot Active';
      notifyListeners();
    }
  }

  Future<void> stopManualOfflineHotspot() async {
    _manualHotspotActive = false;
    _hasPendingDirectTransferRequest = false;
    _isWifiGroupOwner = false;
    _activeWifiGroupOwnerUsername = null;
    _wifiDirectSsid = null;
    _wifiDirectPassphrase = null;
    _wifiDirectGwIp = null;
    if (Platform.isAndroid) {
      await PlatformBridge.removeWifiDirectGroup();
      await PlatformBridge.stopLocalOnlyHotspot();
    }
    await _rebindDiscoveryAfterNetworkChange(reason: 'Normal Wi-Fi Coexistence');
    final onRegularWifi = await _hasExistingWifiNetwork();
    _statusBanner = _isRunning
        ? (onRegularWifi
            ? 'Wi-Fi LAN + BLE Mesh Active'
            : 'Android Wi-Fi + BLE GATT Mesh Active')
        : 'Wi-Fi + BLE Mesh Idle';
    _appendEvent('Stopped manual Offline Hotspot — restored normal Wi-Fi coexistence');
    notifyListeners();
  }

  Future<void> startLinuxHotspot() => _startLinuxHotspotWithTelemetry();

  Future<void> _startLinuxHotspotWithTelemetry() async {
    if (_hotspotTaskRunning) return;
    _hotspotTaskRunning = true;
    try {
      final wifiIf = await _detectLinuxWifiInterface();
      _appendEvent(
        'Hotspot status: Starting MeshChat-Node Wi-Fi hotspot ($wifiIf)...',
      );
      notifyListeners();

      final args = [
        'device',
        'wifi',
        'hotspot',
        'ifname',
        wifiIf,
        'ssid',
        'MeshChat-Node',
        'band',
        'bg',
        'password',
        'meshchat1234',
      ];
      var result = await Process.run('nmcli', args)
          .timeout(const Duration(seconds: 12));
      var out = '${result.stdout}\n${result.stderr}'.trim();

      if (result.exitCode != 0 &&
          (out.toLowerCase().contains('not authorized') ||
              out.toLowerCase().contains('permission') ||
              out.toLowerCase().contains('insufficient') ||
              out.toLowerCase().contains('root'))) {
        _appendEvent('Hotspot status: Requesting elevation via pkexec...');
        notifyListeners();
        result = await Process.run('pkexec', ['nmcli', ...args])
            .timeout(const Duration(seconds: 25));
        out = '${result.stdout}\n${result.stderr}'.trim();
      }

      if (result.exitCode == 0) {
        await _rebindDiscoveryAfterNetworkChange(reason: 'Linux MeshChat-Node');
        _appendEvent(
          'Hotspot status: Active (MeshChat-Node • $_localIp) ${out.isEmpty ? "" : "• $out"}',
        );
      } else {
        _appendEvent(
          'Hotspot status: Failed (exit ${result.exitCode}) ${out.isEmpty ? "No wlan0 adapter" : "• $out"}',
        );
      }
    } catch (e) {
      _appendEvent('Hotspot status: Error ($e)');
    } finally {
      _hotspotTaskRunning = false;
      notifyListeners();
    }
  }

  Future<void> _scanAndAutoConnectMeshHotspot() async {
    if (_hotspotTaskRunning) return;
    if (!_manualHotspotActive &&
        !_isSelfSosActive &&
        !_hasPendingDirectTransferRequest &&
        await _hasExistingWifiNetwork()) {
      return;
    }
    _hotspotTaskRunning = true;
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      _fullClusterGoExpiryMs.removeWhere((_, exp) => exp <= nowMs);
      final ssids = await PlatformBridge.scanWifiSsids();
      final allMatches =
          ssids.where((s) => s.startsWith('MeshChat-Node')).toList();
      final matches = allMatches
          .where((s) => (_fullClusterGoExpiryMs[s] ?? 0) <= nowMs)
          .toList();
      if (allMatches.isNotEmpty && matches.isEmpty) {
        _appendEvent(
          'All visible hotspots are at 8-client capacity — spinning up secondary Wi-Fi Direct cluster',
        );
        unawaited(
          _evaluateDynamicGroupOwnerElection(
            force: true,
            bypassExistingClusterCheck: true,
            allowWhenNoWifiTransfer: true,
          ),
        );
        notifyListeners();
        return;
      }
      if (matches.isEmpty) {
        _appendEvent(
          'Hotspot status: Scanned ${ssids.length} Wi-Fi SSIDs (no MeshChat-Node* found)',
        );
        notifyListeners();
        return;
      }

      final targetSsid = matches.first;
      String? currentSsid;
      try {
        currentSsid = (await WiFiForIoTPlugin.getSSID())?.replaceAll('"', '');
      } catch (_) {}

      if (currentSsid == targetSsid) {
        await _rebindDiscoveryAfterNetworkChange(reason: targetSsid);
        _appendEvent('Hotspot status: Connected to $targetSsid ($_localIp)');
        notifyListeners();
        return;
      }

      _appendEvent(
        'Hotspot status: Found $targetSsid — connecting for off-grid relay...',
      );
      notifyListeners();

      final ok = await WiFiForIoTPlugin.findAndConnect(
        targetSsid,
        password: 'meshchat1234',
        joinOnce: true,
        withInternet: false,
      ).timeout(const Duration(seconds: 12), onTimeout: () => false);

      if (ok) {
        for (var i = 0; i < 4; i++) {
          await _refreshLocalIps();
          if (_localIp != null &&
              (_localIp!.startsWith('10.42.0.') ||
                  _localIp!.startsWith('192.168.'))) {
            break;
          }
          await Future.delayed(const Duration(milliseconds: 500));
        }
        _appendEvent('Hotspot status: Connected to $targetSsid ($_localIp)');
        await _rebindDiscoveryAfterNetworkChange(reason: targetSsid);
      } else {
        _appendEvent('Hotspot status: Could not connect to $targetSsid');
      }
    } catch (e) {
      _appendEvent('Hotspot status: Android Wi-Fi scan error ($e)');
    } finally {
      _hotspotTaskRunning = false;
      notifyListeners();
    }
  }

  Future<void> _rebindDiscoveryAfterNetworkChange({required String reason}) async {
    final account = _account;
    if (account == null) return;

    final prevIp = _localIp;
    await _refreshLocalIps();

    // Keep persistent TCP/UDP listeners bound on ports 45455/45456 so active chats & calls
    // are never interrupted during periodic scans.
    if (_serverSocket == null) {
      await _startTcpServer();
    }
    if (_udpSocket == null) {
      await _startUdpBeaconListener();
    } else if (prevIp != _localIp) {
      try {
        _udpSocket?.joinMulticast(InternetAddress(multicastGroup));
      } catch (_) {}
    }

    if (_lastMdnsIp != _localIp || _bonsoirBroadcast == null) {
      try {
        await _bonsoirBroadcast?.stop();
      } catch (_) {}
      try {
        await _bonsoirDiscovery?.stop();
      } catch (_) {}
      _bonsoirBroadcast = null;
      _bonsoirDiscovery = null;
      await _startMdns(account);
    }

    await _sendUdpPresenceBeacon();
    unawaited(_probeSubnetGatewaysTcp());
    unawaited(_bleService.updateSelfWifiIp(_localIp, _localIps.toList()));
    _appendEvent('Discovery active for $reason ($_localIp:$meshTcpPort)');
    notifyListeners();
  }

  /// Single-click two-way connect: prioritizes locked/discovered Wi-Fi IPv4 TCP socket (port 45455),
  /// refreshes BLE IP sync so BLE-only peers upgrade to Wi-Fi + BLE automatically, and saves friend permanently.
  Future<void> connectToDiscoveredPeer(
    String address, {
    int port = meshTcpPort,
    String? username,
    bool force = true,
  }) async {
    await _refreshLocalIps();
    await _ensurePersistentListenersAlive();

    DiscoveredServicePeer? merged;
    final normQueryUser = username?.trim().toLowerCase();
    for (final item in _discoveredPeers.values) {
      if ((normQueryUser != null && item.username == normQueryUser) ||
          item.address == address ||
          item.wifiAddress == address ||
          item.p2pAddress == address ||
          'ble:${item.bleDeviceId}' == address) {
        merged = item;
        break;
      }
    }

    final targetUser = merged?.username ?? normQueryUser;
    if (targetUser != null && targetUser.isNotEmpty) {
      _removedFriendIds.remove(targetUser);
    }

    final lockedIp = targetUser != null ? _resolveLockedWifiIp(targetUser) : null;
    final wifiTarget = (lockedIp != null && _isValidIpv4(lockedIp))
        ? lockedIp
        : (merged?.wifiAddress != null && _isValidIpv4(merged!.wifiAddress))
            ? merged.wifiAddress!
            : (_isValidIpv4(address) ? address : null);
    final resolvedPort = (merged?.tcpPort ?? 0) > 0 ? merged!.tcpPort : port;

    var tcpOk = false;
    if (wifiTarget != null) {
      _appendEvent('Connecting Wi-Fi TCP -> $wifiTarget:$resolvedPort...');
      await _sendUdpBeaconToHost(wifiTarget);
      tcpOk = await _connectTcp(wifiTarget, resolvedPort);
    } else if (_localIp != null && _localIp!.startsWith('10.42.0.')) {
      // Android connected to MeshChat-Node (10.42.0.1) — probe gateway immediately
      await _sendUdpBeaconToHost('10.42.0.1');
      tcpOk = await _connectTcp('10.42.0.1', meshTcpPort);
    }

    final bleId = merged?.bleDeviceId ??
        (address.startsWith('ble:') ? address.substring(4) : null);
    final peerHasWifiRoute = wifiTarget != null ||
        tcpOk ||
        (targetUser != null && _hasWifiRouteForPeer(targetUser));
    if (tcpOk && targetUser != null && targetUser.isNotEmpty) {
      unawaited(_bleService.disconnectPeerBleGatt(targetUser));
    } else if (!peerHasWifiRoute &&
        Platform.isAndroid &&
        bleId != null &&
        bleId.isNotEmpty) {
      unawaited(_bleService.connectAndHandshake(bleId, force: force));
    }

    if (!tcpOk &&
        merged?.p2pAddress != null &&
        merged!.p2pAddress!.isNotEmpty &&
        Platform.isAndroid) {
      await PlatformBridge.connectP2pPeer(merged.p2pAddress!);
      _appendEvent('Initiated Wi-Fi Direct P2P group (${merged.p2pAddress})');
    }

    if (merged != null) {
      final resolvedWifi = _resolveLockedWifiIp(merged.username) ?? wifiTarget;
      await _upsertPeerReachability(
        username: merged.username,
        displayName: merged.displayName,
        publicKey: merged.publicKeyBase64,
        avatarBase64: merged.avatarBase64,
        reachability: PeerReachability.directWifi,
        hopCount: 1,
        wifiIp: resolvedWifi,
        bleDeviceId: bleId ?? merged.bleDeviceId,
        deviceAddress:
            merged.p2pAddress ?? (bleId != null ? 'ble:$bleId' : null),
        markAsFriend: true,
      );
    }
    notifyListeners();
  }

  Future<void> reconnectSavedFriendsBurst() async {
    final self = _account;
    if (self == null || !_isRunning) return;
    await _refreshLocalIps();
    await _ensurePersistentListenersAlive();
    unawaited(_bleService.ensureScanningAlive());
    await _sendUdpPresenceBeacon();
    unawaited(_probeSubnetGatewaysTcp());
    if (Platform.isAndroid) {
      unawaited(PlatformBridge.discoverDnsSd());
    }

    final savedFriends = (await db.getPeers(self.username))
        .where((p) => p.isFriend)
        .toList();
    for (final friend in savedFriends) {
      if (!friend.isActiveOnline) {
        unawaited(
          ensureFriendConnected(
            friend,
            triggerDiscoveryIfUnreachable: false,
          ),
        );
      }
    }
  }

  Future<void> ensureFriendConnected(
    PeerContact peer, {
    bool triggerDiscoveryIfUnreachable = true,
  }) async {
    if (_account == null) return;
    await _ensurePersistentListenersAlive();

    final targetIp =
        _resolveLockedWifiIp(peer.username) ?? peer.effectiveWifiIp;
    var tcpOk = false;
    if (targetIp != null && _isValidIpv4(targetIp)) {
      await _sendUdpBeaconToHost(targetIp);
      tcpOk = await _connectTcp(targetIp, meshTcpPort);
      if (tcpOk) {
        _lockWifiPeer(peer.username, targetIp, port: meshTcpPort);
        return;
      }
    }

    final disc = _discoveredPeers[peer.username.toLowerCase()];
    if (disc != null) {
      await connectToDiscoveredPeer(
        disc.preferredAddress,
        port: disc.tcpPort,
        username: disc.username,
        force: triggerDiscoveryIfUnreachable,
      );
      if (_hasWifiRouteForPeer(peer.username)) return;
    }

    final bleId = _bleService.deviceIdForUsername(peer.username) ??
        peer.effectiveBleDeviceId;
    if (!_hasWifiRouteForPeer(peer.username) &&
        bleId != null &&
        bleId.isNotEmpty) {
      unawaited(
        _bleService.connectAndHandshake(
          bleId,
          force: triggerDiscoveryIfUnreachable,
        ),
      );
    }

    if (triggerDiscoveryIfUnreachable) {
      await _refreshLocalIps();
      await _bleService.ensureScanningAlive();
      await _sendUdpPresenceBeacon();
      unawaited(_probeSubnetGatewaysTcp());
      if (Platform.isAndroid) {
        unawaited(PlatformBridge.discoverDnsSd());
      }
    }
  }

  bool _isValidIpv4(String? ip) {
    if (ip == null || ip.isEmpty) return false;
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    return !ip.startsWith('127.') && !_localIps.contains(ip);
  }

  bool _hasWifiRouteForPeer(String username) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty) return false;
    if (_resolveLockedWifiIp(norm) != null) return true;
    final route = _router.getRoute(norm);
    return route != null &&
        route.ipAddress != null &&
        _isValidIpv4(route.ipAddress);
  }

  bool _hasLiveTcpSocketForIp(String? ip) {
    if (!_isValidIpv4(ip)) return false;
    return _activeSockets.values.any((s) => !s.closed && s.remoteIp == ip);
  }

  bool _hasLiveTcpSocketForPeer(String username) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty) return false;
    final routeLinks = _router.resolveOutboundLinks(targetPeerId: norm);
    if (routeLinks.any((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)) {
      return true;
    }
    final lockedIp = _lockedWifiPeers[norm]?.ip ?? _discoveredPeers[norm]?.wifiAddress;
    return _hasLiveTcpSocketForIp(lockedIp);
  }

  void _lockWifiPeer(
    String username,
    String ip, {
    int port = meshTcpPort,
    int udpPort = meshUdpPort,
  }) {
    final normUser = username.trim().toLowerCase();
    if (normUser.isEmpty || !_isValidIpv4(ip)) return;
    final existing = _lockedWifiPeers[normUser];
    if (existing != null &&
        existing.ip.startsWith('10.42.0.') &&
        !ip.startsWith('10.42.0.')) {
      return;
    }
    _lockedWifiPeers[normUser] = _LockedWifiTarget(
      ip: ip,
      port: port > 0 ? port : meshTcpPort,
      udpPort: udpPort > 0 ? udpPort : meshUdpPort,
      lockedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final activeCall = voiceCallEngine.state;
    if (activeCall.phase != VoiceCallPhase.idle &&
        activeCall.peerUsername.trim().toLowerCase() == normUser) {
      voiceCallEngine.upgradeToWifiEndpoint(
        ip,
        udpPort: udpPort > 0 ? udpPort : activeUdpPort,
      );
    }
  }

  String? _resolveLockedWifiIp(String username) {
    final normUser = username.trim().toLowerCase();
    final locked = _lockedWifiPeers[normUser]?.ip;
    if (_isValidIpv4(locked)) return locked;
    final disc = _discoveredPeers[normUser]?.wifiAddress;
    if (_isValidIpv4(disc)) return disc;
    final routeIp = _router.getRoute(normUser)?.ipAddress;
    if (_isValidIpv4(routeIp)) return routeIp;
    return null;
  }

  ({String ip, int tcpPort, int udpPort})? _resolvePeerDirectTarget(
    String peerId, {
    PeerContact? peerHint,
  }) {
    final norm = peerId.trim().toLowerCase();
    if (norm.isEmpty) return null;
    final locked = _lockedWifiPeers[norm];
    if (locked != null && _isValidIpv4(locked.ip)) {
      return (
        ip: locked.ip,
        tcpPort: locked.port > 0 ? locked.port : meshTcpPort,
        udpPort: locked.udpPort > 0 ? locked.udpPort : meshUdpPort,
      );
    }
    final disc = _discoveredPeers[norm];
    final discIp = disc?.ipAddress;
    if (discIp != null && _isValidIpv4(discIp)) {
      return (
        ip: discIp,
        tcpPort: disc!.tcpPort > 0 ? disc.tcpPort : meshTcpPort,
        udpPort: disc.udpPort > 0 ? disc.udpPort : meshUdpPort,
      );
    }
    final route = _router.getRoute(norm);
    if (route != null) {
      if (_isValidIpv4(route.ipAddress)) {
        return (
          ip: route.ipAddress!,
          tcpPort: meshTcpPort,
          udpPort: meshUdpPort,
        );
      }
      final linkSockIp = _activeSockets[route.nextHopLinkId]?.remoteIp;
      if (linkSockIp != null && _isValidIpv4(linkSockIp)) {
        return (
          ip: linkSockIp,
          tcpPort: meshTcpPort,
          udpPort: meshUdpPort,
        );
      }
    }
    final hintIp = peerHint?.effectiveWifiIp;
    if (hintIp != null && _isValidIpv4(hintIp)) {
      return (
        ip: hintIp,
        tcpPort: (peerHint?.tcpPort ?? 0) > 0 ? peerHint!.tcpPort : meshTcpPort,
        udpPort: (peerHint?.udpPort ?? 0) > 0 ? peerHint!.udpPort : meshUdpPort,
      );
    }
    return null;
  }

  /// Merges all transports (Wi-Fi IPv4, Wi-Fi Direct P2P, BLE GATT) into ONE unified card per user.
  void _mergeDiscoveredPeer({
    required String username,
    required String displayName,
    String? wifiAddress,
    String? p2pAddress,
    String? bleDeviceId,
    String transportTag = '',
    String keyFingerprint = '',
    String publicKeyBase64 = '',
    String avatarBase64 = '',
    String shortTagHint = '',
    int tcpPort = meshTcpPort,
    int udpPort = meshUdpPort,
  }) {
    final normUser = username.trim().toLowerCase();
    if (normUser.isEmpty || normUser == _account?.username.toLowerCase()) return;

    if (wifiAddress != null && _isValidIpv4(wifiAddress)) {
      _lockWifiPeer(
        normUser,
        wifiAddress,
        port: tcpPort > 0 ? tcpPort : meshTcpPort,
        udpPort: udpPort > 0 ? udpPort : meshUdpPort,
      );
    }

    if (bleDeviceId != null && bleDeviceId.isNotEmpty) {
      _discoveredPeers.removeWhere((key, existing) {
        if (key == normUser) return false;
        final sameBle = existing.bleDeviceId == bleDeviceId;
        final isPlaceholder = key.startsWith('ble_');
        final isTruncatedMatch = !normUser.startsWith('ble_') &&
            key.length >= 16 &&
            normUser.startsWith(key) &&
            sameBle;
        return (sameBle && isPlaceholder) || isTruncatedMatch;
      });
    }

    var targetKey = normUser;
    if (bleDeviceId != null && bleDeviceId.isNotEmpty) {
      if (normUser.startsWith('ble_')) {
        final canonical = _bleService.canonicalUsernameForDevice(bleDeviceId);
        if (canonical != null && canonical.isNotEmpty) {
          targetKey = canonical;
          _discoveredPeers.remove(normUser);
        }
      }
      if (targetKey == normUser) {
        for (final entry in _discoveredPeers.entries.toList()) {
          if (entry.key == normUser) break;
          if (entry.value.bleDeviceId == bleDeviceId ||
              (!normUser.startsWith('ble_') &&
                  normUser.length >= 16 &&
                  entry.key.startsWith(normUser))) {
            if (!entry.key.startsWith('ble_')) {
              targetKey = entry.key;
              break;
            }
          }
        }
      }
    }

    final prev = _discoveredPeers[targetKey];
    final lockedIp = _lockedWifiPeers[targetKey]?.ip;
    final nextTransports = <String>{
      ...?prev?.transports,
      if (transportTag.isNotEmpty) transportTag,
      if (lockedIp != null) 'Wi-Fi',
      if (wifiAddress != null && wifiAddress.isNotEmpty) 'Wi-Fi',
      if (p2pAddress != null && p2pAddress.isNotEmpty) 'Wi-Fi',
      if (bleDeviceId != null && bleDeviceId.isNotEmpty) 'BLE',
    };

    final mergedWifi = _pickBetterWifiIp(prev?.wifiAddress ?? lockedIp, wifiAddress);
    final mergedP2p = (p2pAddress != null && p2pAddress.isNotEmpty)
        ? p2pAddress
        : prev?.p2pAddress;
    final mergedBle = (bleDeviceId != null && bleDeviceId.isNotEmpty)
        ? bleDeviceId
        : prev?.bleDeviceId;

    final betterDisplay = (displayName.trim().isNotEmpty &&
            displayName.trim().toLowerCase() != normUser)
        ? displayName.trim()
        : (prev != null && prev.displayName.trim().isNotEmpty
            ? prev.displayName
            : (displayName.trim().isNotEmpty ? displayName.trim() : targetKey));

    final bestAddress = (mergedWifi != null && mergedWifi.isNotEmpty)
        ? mergedWifi
        : (mergedP2p != null && mergedP2p.isNotEmpty)
            ? mergedP2p
            : (mergedBle != null && mergedBle.isNotEmpty)
                ? 'ble:$mergedBle'
                : (prev?.address ?? '');

    final mergedAvatar = avatarBase64.isNotEmpty
        ? avatarBase64
        : (prev?.avatarBase64 ?? '');
    final mergedPub = publicKeyBase64.isNotEmpty
        ? publicKeyBase64
        : (prev?.publicKeyBase64 ?? '');
    final mergedFp = keyFingerprint.isNotEmpty
        ? keyFingerprint
        : (prev?.keyFingerprint ?? '');
    final mergedHint = shortTagHint.trim().isNotEmpty
        ? shortTagHint.trim().toUpperCase()
        : (prev?.shortTagHint ?? '');
    final mergedPort = tcpPort > 0
        ? tcpPort
        : ((prev?.tcpPort ?? 0) > 0 ? prev!.tcpPort : meshTcpPort);
    final mergedUdpPort = udpPort > 0
        ? udpPort
        : ((prev?.udpPort ?? 0) > 0 ? prev!.udpPort : meshUdpPort);

    final badge = nextTransports.contains('Wi-Fi') && nextTransports.contains('BLE')
        ? 'Wi-Fi + BLE'
        : nextTransports.contains('Wi-Fi')
            ? 'Wi-Fi'
            : nextTransports.contains('BLE')
                ? 'BLE'
                : (prev?.transportLabel ?? 'Mesh Node');

    _discoveredPeers[targetKey] = DiscoveredServicePeer(
      address: bestAddress,
      wifiAddress: mergedWifi,
      p2pAddress: mergedP2p,
      bleDeviceId: mergedBle,
      username: targetKey,
      displayName: betterDisplay,
      keyFingerprint: mergedFp,
      publicKeyBase64: mergedPub,
      shortTagHint: mergedHint,
      avatarBase64: mergedAvatar,
      transportLabel: badge,
      transports: nextTransports,
      tcpPort: mergedPort,
      udpPort: mergedUdpPort,
      lastSeenMs: DateTime.now().millisecondsSinceEpoch,
      isOnline: true,
    );
    _recordPeerHeartbeat(
      targetKey,
      wifiIp: mergedWifi,
      bleDeviceId: mergedBle,
      tcpPort: mergedPort,
      udpPort: mergedUdpPort,
    );
  }

  void _recordPeerHeartbeat(
    String username, {
    String? wifiIp,
    String? bleDeviceId,
    int? tcpPort,
    int? udpPort,
  }) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty || norm == _account?.username.toLowerCase()) return;
    final now = DateTime.now();
    _peerLastSeen[norm] = now;
    if (wifiIp != null && _isValidIpv4(wifiIp)) {
      _lockWifiPeer(
        norm,
        wifiIp,
        port: (tcpPort ?? 0) > 0 ? tcpPort! : meshTcpPort,
        udpPort: (udpPort ?? 0) > 0 ? udpPort! : meshUdpPort,
      );
    }
    final disc = _discoveredPeers[norm];
    if (disc != null) {
      _discoveredPeers[norm] = disc.copyWith(
        lastSeenMs: now.millisecondsSinceEpoch,
        isOnline: true,
        tcpPort: (tcpPort ?? 0) > 0 ? tcpPort : null,
        udpPort: (udpPort ?? 0) > 0 ? udpPort : null,
      );
      _schedulePeerListNotify();
    }
  }

  /// Throttles peer list UI rebuilds to at most once every 500ms so cards stay stable.
  void _schedulePeerListNotify() {
    if (_peerListNotifyTimer != null) {
      _peerListNotifyPending = true;
      return;
    }
    notifyListeners();
    _peerListNotifyPending = false;
    _peerListNotifyTimer = Timer(const Duration(milliseconds: 500), () {
      _peerListNotifyTimer = null;
      if (_peerListNotifyPending) {
        _peerListNotifyPending = false;
        notifyListeners();
      }
    });
  }

  Future<void> _checkPeerHeartbeats() async {
    final self = _account;
    if (self == null) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var typingPruned = false;
    _typingExpiryMs.removeWhere((_, exp) {
      if (exp <= nowMs) {
        typingPruned = true;
        return true;
      }
      return false;
    });
    if (typingPruned) {
      notifyListeners();
    }

    final now = DateTime.now();
    final expirySec = adaptivePeerExpirySec;
    final expired = <String>{};

    for (final entry in _peerLastSeen.entries.toList()) {
      if (now.difference(entry.value).inSeconds > expirySec &&
          !_hasLiveTcpSocketForPeer(entry.key)) {
        expired.add(entry.key);
      }
    }
    for (final entry in _discoveredPeers.entries) {
      if (now.difference(entry.value.lastSeen).inSeconds > expirySec &&
          !_hasLiveTcpSocketForPeer(entry.key)) {
        expired.add(entry.key);
      }
    }

    if (expired.isEmpty) return;
    for (final username in expired) {
      await _markPeerOffline(
        username,
        reason: 'No heartbeat for >${expirySec}s',
      );
    }
  }

  Future<void> _markPeerOffline(
    String username, {
    required String reason,
  }) async {
    final self = _account;
    final norm = username.trim().toLowerCase();
    if (self == null || norm.isEmpty || norm == self.username.toLowerCase()) {
      return;
    }
    final isExplicitDeparture = reason.contains('PEER_OFFLINE') ||
        reason.toLowerCase().contains('blocked') ||
        reason.toLowerCase().contains('removed');
    if (!isExplicitDeparture && _hasLiveTcpSocketForPeer(norm)) {
      return;
    }
    if (!_markingOffline.add(norm)) return;

    try {
      final prevDisc = _discoveredPeers.remove(norm);
      _peerLastSeen.remove(norm);
      if (isExplicitDeparture) {
        _lockedWifiPeers.remove(norm);
      }
      _knownActiveNeighborIds.remove(norm);
      final wasGo = _activeWifiGroupOwnerUsername == norm;
      if (wasGo) {
        _activeWifiGroupOwnerUsername = null;
      }

      final staleBleId =
          prevDisc?.bleDeviceId ?? _bleService.deviceIdForUsername(norm);
      if (staleBleId != null && staleBleId.isNotEmpty) {
        _discoveredPeers.removeWhere(
          (k, v) => v.bleDeviceId == staleBleId && k.startsWith('ble_'),
        );
      }
      await _bleService.clearPeerRoute(norm);

      final removedLinks = _router.unregisterPeer(norm);
      for (final linkId in removedLinks) {
        final session = _activeSockets.remove(linkId);
        if (session != null) {
          session.closed = true;
          try {
            session.socket.destroy();
          } catch (_) {}
        }
      }

      final preservedWifi =
          isExplicitDeparture ? null : _lockedWifiPeers[norm]?.ip;
      final existing = await db.getPeer(self.username, norm);
      if (existing != null) {
        await db.upsertPeer(
          existing.copyWith(
            reachability: PeerReachability.offline,
            hopCount: 0,
            clearViaPeerName: true,
            clearWifiIp: isExplicitDeparture || preservedWifi == null,
            wifiIp: preservedWifi,
            clearBleDeviceId: true,
            clearDeviceAddress: true,
          ),
        );
      }

      _appendEvent('Peer @$norm went Offline ($reason)');
      if (wasGo &&
          Platform.isAndroid &&
          (_manualHotspotActive || _isSelfSosActive)) {
        _appendEvent('Group Owner @$norm left — re-electing offline Wi-Fi GO');
        unawaited(
          _evaluateDynamicGroupOwnerElection(
            force: true,
            allowWhenNoWifiTransfer: true,
          ),
        );
      }
      onPeersUpdated?.call();
      notifyListeners();
    } finally {
      _markingOffline.remove(norm);
    }
  }

  void _sendTcpHeartbeatToAll() {
    final self = _account;
    if (self == null || _activeSockets.isEmpty) return;
    final pkt = MeshPacket(
      type: MeshPacketType.heartbeat,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      receiverId: MeshPacket.broadcastTarget,
      hopCount: 1,
      maxHops: 1,
      visitedNodes: [self.username],
      senderIp: _localIp,
    );
    final bytes = pkt.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, bytes);
    }
  }

  Future<void> _broadcastPeerOfflineGoodbye(LocalAccount self) async {
    final sock = _udpSocket;
    if (sock != null) {
      final udpPayload = utf8.encode(
        'PEER_OFFLINE|${self.username}|${self.displayName}',
      );
      final targets = <String>{
        multicastGroup,
        '255.255.255.255',
        '10.42.0.1',
        '10.42.0.255',
        '192.168.43.1',
        '192.168.43.255',
        '192.168.49.1',
        '192.168.49.255',
        '192.168.137.1',
        '192.168.137.255',
        for (final locked in _lockedWifiPeers.values) locked.ip,
        for (final session in _activeSockets.values) session.remoteIp,
      };
      for (final ip in _localIps) {
        if (!ip.contains('.')) continue;
        final prefix = ip.substring(0, ip.lastIndexOf('.'));
        targets.add('$prefix.1');
        targets.add('$prefix.255');
      }
      for (final host in targets) {
        if (_localIps.contains(host)) continue;
        try {
          sock.send(udpPayload, InternetAddress(host), meshUdpPort);
        } catch (_) {}
      }
    }

    if (_activeSockets.isNotEmpty) {
      final pkt = MeshPacket(
        type: MeshPacketType.peerOffline,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        receiverId: MeshPacket.broadcastTarget,
        hopCount: 1,
        maxHops: 1,
        visitedNodes: [self.username],
        senderIp: _localIp,
      );
      final tcpBytes = pkt.toJsonBytes();
      for (final entry in _activeSockets.entries.toList()) {
        if (_sendFrame(entry.key, tcpBytes)) {
          try {
            await entry.value.socket
                .flush()
                .timeout(const Duration(milliseconds: 120));
          } catch (_) {}
        }
      }
    }

    try {
      await _bleService
          .broadcastPeerOffline(self.username)
          .timeout(const Duration(milliseconds: 300));
    } catch (_) {}
  }

  String? _pickBetterWifiIp(String? existing, String? incoming) {
    if (incoming == null || incoming.isEmpty) return existing;
    if (existing == null || existing.isEmpty) return incoming;
    if (incoming.startsWith('10.42.0.') && !existing.startsWith('10.42.0.')) {
      return incoming;
    }
    if (existing.startsWith('10.42.0.') && !incoming.startsWith('10.42.0.')) {
      return existing;
    }
    return incoming;
  }

  Future<void> _evaluateDynamicGroupOwnerElection({
    bool force = false,
    bool bypassExistingClusterCheck = false,
    bool allowWhenNoWifiTransfer = false,
  }) async {
    final self = _account;
    if (!Platform.isAndroid || !_isRunning || self == null) return;
    if (_localIp != null && _localIp!.startsWith('10.42.0.')) return;
    if (_isWifiGroupOwner ||
        (!bypassExistingClusterCheck && _activeSockets.isNotEmpty)) {
      return;
    }
    // Non-intrusive Wi-Fi Coexistence: never tear down or disrupt a regular
    // Wi-Fi router/hotspot. Only create Wi-Fi Direct / Hotspot when explicitly
    // requested by user ("Start Offline Hotspot") or off-grid emergency/transfer.
    if (await _hasExistingWifiNetwork()) return;
    if (!_manualHotspotActive &&
        !_isSelfSosActive &&
        !allowWhenNoWifiTransfer &&
        !_hasPendingDirectTransferRequest) {
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    _fullClusterGoExpiryMs.removeWhere((_, exp) => exp <= now);
    if (!force && now - _lastGroupElectionMs < 12000) return;

    final bleCandidates = _discoveredPeers.values
        .where((d) =>
            d.isOnline &&
            d.hasBle &&
            !d.username.startsWith('ble_') &&
            !_hasWifiRouteForPeer(d.username) &&
            (_fullClusterGoExpiryMs[d.username] ?? 0) <= now)
        .toList();
    if (bleCandidates.isEmpty) return;

    await _ensureLocalDeviceId();
    var selfWins = true;
    for (final c in bleCandidates) {
      final peerDid = _peerElectionIds[c.username] ?? c.username.toUpperCase();
      final cmp = _localDeviceId.compareTo(peerDid);
      if (cmp < 0 || (cmp == 0 && self.username.compareTo(c.username) < 0)) {
        selfWins = false;
        break;
      }
    }

    if (!selfWins) return;
    _lastGroupElectionMs = now;
    _appendEvent(
      'Elected Wi-Fi Direct GO ($_localDeviceId) for ${bleCandidates.length} BLE peer(s)',
    );
    final res = await PlatformBridge.createWifiDirectGroup();
    final ssid = res['ssid'] as String? ?? '';
    final pwd = res['passphrase'] as String? ?? '';
    final gwIp = res['ip'] as String? ?? '192.168.49.1';
    if (ssid.isNotEmpty) {
      _isWifiGroupOwner = true;
      _activeWifiGroupOwnerUsername = self.username;
      _wifiDirectSsid = ssid;
      _wifiDirectPassphrase = pwd;
      _wifiDirectGwIp = gwIp;
      await _bleService.broadcastRawFrameToBleOnlyPeers(
        {
          't': 'wifi_cred',
          'u': self.username,
          'did': _localDeviceId,
          'ssid': ssid,
          'pwd': pwd,
          'gw': gwIp,
          'clients': connectedWifiClusterClientCount,
          'max': maxClusterClients,
          'full': isWifiClusterFull,
        },
        includeWifiPeers: true,
      );
    }
  }

  Future<void> _onBlePeerDiscovered(BleDiscoveredPeer peer) async {
    final self = _account;
    if (self == null) return;
    final rawUser = peer.username.trim().toLowerCase();
    final canonical = MeshGroup.isTemporaryBleId(rawUser)
        ? _bleService.canonicalUsernameForDevice(peer.deviceId)
        : rawUser;
    final effectiveUser = (canonical != null && canonical.isNotEmpty)
        ? canonical
        : rawUser;
    if (effectiveUser.isEmpty ||
        effectiveUser == self.username.toLowerCase() ||
        isPeerBlocked(effectiveUser)) {
      return;
    }
    final isPlaceholder = MeshGroup.isTemporaryBleId(effectiveUser);
    if (!isPlaceholder) {
      _mergeDiscoveredPeer(
        username: effectiveUser,
        displayName: peer.displayName == rawUser ? effectiveUser : peer.displayName,
        bleDeviceId: peer.deviceId,
        transportTag: 'BLE',
        tcpPort: 0,
      );
    }
    // Keep BLE strictly isolated from Wi-Fi routes: update ONLY bleDeviceId while
    // preserving locked/existing wifiIp and active Wi-Fi reachability.
    final lockedIp = isPlaceholder ? null : _resolveLockedWifiIp(effectiveUser);
    final hasWifiOrSocket = !isPlaceholder &&
        (lockedIp != null ||
            _hasWifiRouteForPeer(effectiveUser) ||
            _hasLiveTcpSocketForPeer(effectiveUser));
    if (!isPlaceholder) {
      final existing = await db.getPeer(self.username, effectiveUser);
      if (existing != null) {
        await _upsertPeerReachability(
          username: effectiveUser,
          displayName: peer.displayName == rawUser ? existing.displayName : peer.displayName,
          publicKey: '',
          reachability: existing.reachability == PeerReachability.meshRelay
              ? PeerReachability.meshRelay
              : PeerReachability.directWifi,
          hopCount: existing.hopCount > 0 ? existing.hopCount : 1,
          wifiIp: lockedIp ?? existing.effectiveWifiIp,
          bleDeviceId: peer.deviceId,
          deviceAddress: existing.deviceAddress ?? 'ble:${peer.deviceId}',
        );
      }
    }
    if (Platform.isAndroid && !hasWifiOrSocket) {
      unawaited(_bleService.connectAndHandshake(peer.deviceId, force: false));
    }
    if (!isPlaceholder) {
      _notifyNeighborInRange(effectiveUser);
      unawaited(_flushPendingRelayQueue());
      _schedulePeerListNotify();
    }
  }

  Future<void> _onBleFrameReceived(BleIncomingFrame frame) async {
    final self = _account;
    if (self == null) return;
    final json = frame.json;
    final type = json['t'] as String? ?? '';

    if (type == 'mesh_pkt') {
      final rawPkt = json['pkt'];
      if (rawPkt is! Map) return;
      final pkt = MeshPacket.fromJson(rawPkt.cast<String, dynamic>());
      if (pkt == null) return;
      if (isPeerBlocked(pkt.senderId)) return;
      if (_router.hasSeenRecently(pkt.packetId)) return;
      if (pkt.senderId.trim().toLowerCase() == self.username.toLowerCase() ||
          MeshRouter.hasVisitedNode(pkt, self.username)) {
        return;
      }

      final normTarget = pkt.receiverId.trim().toLowerCase();
      final isDirectToSelfOrMediaStream =
          normTarget == self.username.toLowerCase() ||
              pkt.type == MeshPacketType.voicePcm ||
              pkt.type == MeshPacketType.videoFrame;
      if (isDirectToSelfOrMediaStream) {
        await _processBleMeshPacket(frame.deviceId, pkt);
      } else {
        _enqueueRateLimitedRelay(
          fromLinkId: 'ble:${frame.deviceId}',
          packet: pkt,
          bleDeviceId: frame.deviceId,
        );
      }
      return;
    }

    final senderId = (json['u'] as String? ?? '').trim().toLowerCase();
    if (senderId.isEmpty ||
        senderId == self.username ||
        isPeerBlocked(senderId)) {
      return;
    }

    if (type == 'peer_offline') {
      await _markPeerOffline(
        senderId,
        reason: 'PEER_OFFLINE BLE frame',
      );
      return;
    }

    final senderDid = json['did'] as String? ?? '';
    if (senderDid.isNotEmpty) {
      _peerElectionIds[senderId] = senderDid;
    }

    _recordPeerHeartbeat(senderId, bleDeviceId: frame.deviceId);
    _bleService.bindUsernameToDevice(senderId, frame.deviceId);
    final senderName = (json['n'] as String? ?? senderId).trim();
    final bleAddr = 'ble:${frame.deviceId}';

    if (type == 'wifi_cred') {
      final ssid = (json['ssid'] as String? ?? '').trim();
      final pwd = json['pwd'] as String? ?? '';
      final gw = (json['gw'] as String? ?? '192.168.49.1').trim();
      final isFull = json['full'] as bool? ?? false;
      final clientCount = (json['clients'] as num?)?.toInt() ?? 0;
      if (ssid.isEmpty) return;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (isFull || clientCount >= maxClusterClients) {
        final alreadyMarked = (_fullClusterGoExpiryMs[senderId] ?? 0) > nowMs;
        _fullClusterGoExpiryMs[senderId] = nowMs + 60000;
        _fullClusterGoExpiryMs[ssid] = nowMs + 60000;
        if (!alreadyMarked) {
          _appendEvent(
            'Cluster @$senderId ($ssid) reached $maxClusterClients Wi-Fi clients — forming secondary Wi-Fi Direct cluster + $clusterBridgeModeLabel',
          );
        }
        if (Platform.isAndroid &&
            !_isWifiGroupOwner &&
            _activeWifiGroupOwnerUsername != senderId &&
            (_manualHotspotActive ||
                _isSelfSosActive ||
                _peersWithPendingOutbox.isNotEmpty ||
                _hasPendingDirectTransferRequest)) {
          unawaited(
            _evaluateDynamicGroupOwnerElection(
              force: true,
              bypassExistingClusterCheck: true,
              allowWhenNoWifiTransfer: true,
            ),
          );
        }
        notifyListeners();
        return;
      }

      _activeWifiGroupOwnerUsername = senderId;
      _appendEvent('BLE received Wi-Fi Direct credentials for $ssid from @$senderId ($clientCount/$maxClusterClients)');
      final shouldJoinOffGridCluster = Platform.isAndroid &&
          (_localIp == null || !_localIp!.startsWith('10.42.0.')) &&
          (_isSelfSosActive ||
              _manualHotspotActive ||
              _peersWithPendingOutbox.isNotEmpty ||
              _hasPendingDirectTransferRequest) &&
          !(await _hasExistingWifiNetwork());
      if (shouldJoinOffGridCluster) {
        unawaited(() async {
          try {
            final currentSsid =
                (await WiFiForIoTPlugin.getSSID())?.replaceAll('"', '');
            if (currentSsid != ssid) {
              await WiFiForIoTPlugin.findAndConnect(
                ssid,
                password: pwd,
                joinOnce: true,
                withInternet: false,
              ).timeout(const Duration(seconds: 12), onTimeout: () => false);
            }
            await _rebindDiscoveryAfterNetworkChange(reason: 'Wi-Fi Direct $ssid');
            await _connectTcp(gw, meshTcpPort);
          } catch (_) {}
        }());
      }
      notifyListeners();
      return;
    }

    if (type == 'hello') {
      final pubKey = json['k'] as String? ?? '';
      final avatar = json['a'] as String? ?? '';
      final peerPort = json['p'] as int? ?? meshTcpPort;

      // Pick best reachable Wi-Fi IPv4 sent by peer over BLE GATT
      final candidates = <String>[
        if (json['ip'] is String) json['ip'] as String,
        if (json['ips'] is List)
          ...(json['ips'] as List).whereType<String>(),
      ];
      String? syncedWifiIp;
      for (final ip in candidates) {
        if (!_isValidIpv4(ip)) continue;
        if (ip.startsWith('10.42.0.')) {
          syncedWifiIp = ip;
          break;
        }
        syncedWifiIp ??= ip;
      }

      if (syncedWifiIp != null) {
        _lockWifiPeer(senderId, syncedWifiIp, port: peerPort);
      }

      _mergeDiscoveredPeer(
        username: senderId,
        displayName: senderName,
        wifiAddress: syncedWifiIp,
        bleDeviceId: frame.deviceId,
        publicKeyBase64: pubKey,
        avatarBase64: avatar,
        transportTag: syncedWifiIp != null ? 'Wi-Fi' : 'BLE',
        tcpPort: syncedWifiIp != null ? peerPort : 0,
      );

      final lockedIp = _resolveLockedWifiIp(senderId) ?? syncedWifiIp;
      await _upsertPeerReachability(
        username: senderId,
        displayName: senderName,
        publicKey: pubKey,
        avatarBase64: avatar,
        reachability: PeerReachability.directWifi,
        hopCount: 1,
        wifiIp: lockedIp,
        bleDeviceId: frame.deviceId,
        deviceAddress: bleAddr,
        markAsFriend: false,
      );

      if (syncedWifiIp != null) {
        _appendEvent(
          'Wi-Fi + BLE upgraded @$senderId -> $syncedWifiIp:$peerPort',
        );
        unawaited(_sendUdpBeaconToHost(syncedWifiIp));
        unawaited(() async {
          final tcpUp = await _connectTcp(syncedWifiIp!, peerPort);
          if (tcpUp) {
            await _bleService.disconnectPeerBleGatt(senderId);
          }
        }());
      } else {
        _appendEvent('BLE Handshake synced @$senderId ($senderName)');
      }
      unawaited(_flushPendingRelayQueue());
      notifyListeners();
      return;
    }

    if (type == 'del_msg') {
      final msgId = json['id'] as String? ?? '';
      if (msgId.isNotEmpty) {
        final existing = await db.getMessageById(self.username, msgId);
        if (existing != null) {
          await db.updateMessage(
            existing.copyWith(
              content: '🚫 This message was deleted',
              isDeleted: true,
              isPinned: false,
              clearMediaLocalPath: true,
            ),
          );
        } else {
          await db.deleteMessage(
            ownerUsername: self.username,
            peerUsername: senderId,
            messageId: msgId,
          );
        }
        onMessagesUpdated?.call(senderId);
        onPeersUpdated?.call();
        _appendEvent('BLE Deleted message from @$senderId');
        notifyListeners();
      }
      return;
    }

    if (type == 'ack') {
      final msgId = json['id'] as String? ?? '';
      if (msgId.isNotEmpty) {
        await db.updateMessageDelivery(
          messageId: msgId,
          status: DeliveryStatus.delivered,
          hopCount: 1,
          viaPath: 'BLE GATT',
        );
        onMessagesUpdated?.call(senderId);
        _appendEvent('BLE Delivery ACK from @$senderId');
        notifyListeners();
      }
      return;
    }

    if (type == 'msg') {
      final msgId = json['id'] as String? ?? const Uuid().v4();
      final ts = json['ts'] as int? ?? DateTime.now().millisecondsSinceEpoch;
      var body = json['b'] as String? ?? '';
      final isEnc = json['enc'] as bool? ?? false;
      final senderPubKey = json['k'] as String? ?? '';
      final iv = json['iv'] as String? ?? '';

      if (isEnc && senderPubKey.isNotEmpty && iv.isNotEmpty) {
        try {
          body = await CryptoService.decryptFromPeer(
            cipherTextBase64: body,
            ivBase64: iv,
            receiverPrivateKeyJson: self.privateKeyJson,
            senderPublicKeyBase64: senderPubKey,
          );
        } catch (_) {}
      }

      final msg = ChatMessage(
        id: msgId,
        ownerUsername: self.username,
        peerUsername: senderId,
        senderId: senderId,
        receiverId: self.username,
        content: body,
        kind: MessageKind.text,
        timestamp: ts,
        isOutgoing: false,
        status: DeliveryStatus.delivered,
        hopCount: 1,
        viaPath: 'BLE GATT',
      );
      await db.insertMessage(msg);

      _removedFriendIds.remove(senderId);
      final existingPeer = await db.getPeer(self.username, senderId);
      final unread = _activeChatPeerId == senderId
          ? 0
          : (existingPeer?.unreadCount ?? 0) + 1;

      final preservedWifi =
          _resolveLockedWifiIp(senderId) ?? existingPeer?.effectiveWifiIp;
      await db.upsertPeer(
        PeerContact(
          ownerUsername: self.username,
          username: senderId,
          displayName: senderName,
          publicKeyBase64: senderPubKey.isNotEmpty
              ? senderPubKey
              : (existingPeer?.publicKeyBase64 ?? ''),
          avatarBase64: existingPeer?.avatarBase64 ?? '',
          isFriend: existingPeer?.isFriend ?? false,
          reachability: PeerReachability.directWifi,
          hopCount: 1,
          wifiIp: preservedWifi,
          bleDeviceId: frame.deviceId,
          lastIpAddress: preservedWifi,
          deviceAddress: existingPeer?.deviceAddress ?? bleAddr,
          lastMessagePreview: body,
          lastSeenMs: ts,
          unreadCount: unread,
          isMuted: existingPeer?.isMuted ?? false,
        ),
      );
      onMessagesUpdated?.call(senderId);
      onPeersUpdated?.call();
      _appendEvent('BLE Message received from @$senderId');
      if (existingPeer?.isMuted != true) {
        onIncomingMessageNotification?.call(
          IncomingNotificationEvent(
            conversationKey: senderId,
            senderUsername: senderId,
            senderDisplayName: senderName,
            isGroup: false,
            title: senderName,
            body: body,
            kind: MessageKind.text,
          ),
        );
      }

      await _bleService.sendJsonFrame(
        frame.deviceId,
        {
          't': 'ack',
          'id': msgId,
          'u': self.username,
        },
        allowConnect: false,
      );
      notifyListeners();
    }
  }

  void _enqueueRateLimitedRelay({
    required String fromLinkId,
    required MeshPacket packet,
    String? bleDeviceId,
  }) {
    if (!_isRunning) return;
    final incomingPriority = MeshRouter.isPriorityControlOrChat(packet.type);
    if (_relayIngressQueue.length >= maxRelayIngressQueue) {
      _QueuedRelayTask? dropTarget;
      for (final item in _relayIngressQueue) {
        if (!MeshRouter.isPriorityControlOrChat(item.packet.type)) {
          dropTarget = item;
          break;
        }
      }
      if (dropTarget != null) {
        _relayIngressQueue.remove(dropTarget);
      } else if (incomingPriority) {
        _relayIngressQueue.removeFirst();
      } else {
        return;
      }
    }
    final wasEmpty = _relayIngressQueue.isEmpty;
    _relayIngressQueue.addLast(
      _QueuedRelayTask(
        fromLinkId: fromLinkId,
        packet: packet,
        bleDeviceId: bleDeviceId,
      ),
    );
    _ensureRelayDrainTimer();
    if (wasEmpty && !_drainingRelayQueue) {
      unawaited(_drainRelayIngressStep());
    }
  }

  void _ensureRelayDrainTimer() {
    if (_relayDrainTimer != null) return;
    _relayDrainTimer = Timer.periodic(
      const Duration(milliseconds: 20),
      (_) => unawaited(_drainRelayIngressStep()),
    );
  }

  Future<void> _drainRelayIngressStep() async {
    if (!_isRunning || _drainingRelayQueue) return;
    if (_relayIngressQueue.isEmpty) {
      _relayDrainTimer?.cancel();
      _relayDrainTimer = null;
      return;
    }
    _drainingRelayQueue = true;
    try {
      while (_isRunning && _relayIngressQueue.isNotEmpty) {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        while (_relayDispatchTimestampsMs.isNotEmpty &&
            nowMs - _relayDispatchTimestampsMs.first >= 1000) {
          _relayDispatchTimestampsMs.removeFirst();
        }
        if (_relayDispatchTimestampsMs.length >= effectiveRelayRateCapPerSec) {
          break;
        }
        final task = _relayIngressQueue.removeFirst();
        _relayDispatchTimestampsMs.addLast(nowMs);
        try {
          if (task.isBle) {
            await _processBleMeshPacket(task.bleDeviceId!, task.packet);
          } else {
            await _processIncomingPacket(task.fromLinkId, task.packet);
          }
        } catch (_) {}
      }
      if (_relayIngressQueue.isEmpty) {
        _relayDrainTimer?.cancel();
        _relayDrainTimer = null;
      }
    } finally {
      _drainingRelayQueue = false;
    }
  }

  Future<void> _processBleMeshPacket(String deviceId, MeshPacket pkt) async {
    final self = _account;
    if (self == null) return;
    final normSelf = self.username.trim().toLowerCase();
    final normSender = pkt.senderId.trim().toLowerCase();
    if (normSender.isEmpty || normSender == normSelf || isPeerBlocked(normSender)) {
      return;
    }
    if (MeshRouter.hasVisitedNode(pkt, normSelf)) return;
    _bleService.bindUsernameToDevice(normSender, deviceId);
    final bleRssi = _bleService.rssiForDevice(deviceId);
    await _processIncomingPacket(
      'ble:$deviceId',
      pkt,
      linkRssiDbm: bleRssi,
    );
  }

  Future<void> _onAndroidP2pEvent(Map<dynamic, dynamic> event) async {
    final kind = event['event'] as String?;
    final self = _account;
    if (self == null) return;

    if (kind == 'dnsSdPeer') {
      final addr = event['deviceAddress'] as String? ?? '';
      final username = event['username'] as String? ?? '';
      final displayName = event['displayName'] as String? ?? username;
      final fp = event['fingerprint'] as String? ?? '';
      final port = event['port'] as int? ?? meshTcpPort;
      if (username.isEmpty ||
          username == self.username ||
          isPeerBlocked(username)) {
        return;
      }

      _mergeDiscoveredPeer(
        username: username,
        displayName: displayName,
        p2pAddress: addr,
        keyFingerprint: fp,
        transportTag: 'Wi-Fi',
        tcpPort: port,
      );
      final existingPeer = await db.getPeer(self.username, username);
      final resolvedWifi =
          _resolveLockedWifiIp(username) ?? existingPeer?.effectiveWifiIp;
      await db.upsertPeer(
        PeerContact(
          ownerUsername: self.username,
          username: username,
          displayName: displayName,
          publicKeyBase64: existingPeer?.publicKeyBase64 ?? '',
          avatarBase64: existingPeer?.avatarBase64 ?? '',
          isFriend: existingPeer?.isFriend ?? false,
          reachability: PeerReachability.directWifi,
          hopCount: 1,
          wifiIp: resolvedWifi,
          bleDeviceId: existingPeer?.effectiveBleDeviceId,
          lastIpAddress: resolvedWifi,
          deviceAddress: addr,
          lastMessagePreview: existingPeer?.lastMessagePreview ?? '',
          lastSeenMs: DateTime.now().millisecondsSinceEpoch,
          unreadCount: existingPeer?.unreadCount ?? 0,
          isMuted: existingPeer?.isMuted ?? false,
        ),
      );
      _appendEvent('DNS-SD discovered $displayName (@$username)');
      notifyListeners();
    } else if (kind == 'p2pGroupStarted') {
      final ssid = event['ssid'] as String? ?? '';
      final pwd = event['passphrase'] as String? ?? '';
      final gwIp = event['groupOwnerIp'] as String? ?? '192.168.49.1';
      _isWifiGroupOwner = true;
      _activeWifiGroupOwnerUsername = self.username;
      _wifiDirectSsid = ssid;
      _wifiDirectPassphrase = pwd;
      _wifiDirectGwIp = gwIp;
      await _rebindDiscoveryAfterNetworkChange(reason: 'P2P GO $ssid');
      _appendEvent('Wi-Fi Direct Group Owner active: $ssid ($gwIp)');
      await _bleService.broadcastRawFrameToBleOnlyPeers(
        {
          't': 'wifi_cred',
          'u': self.username,
          'did': _localDeviceId,
          'ssid': ssid,
          'pwd': pwd,
          'gw': gwIp,
          'clients': connectedWifiClusterClientCount,
          'max': maxClusterClients,
          'full': isWifiClusterFull,
        },
        includeWifiPeers: true,
      );
      notifyListeners();
    } else if (kind == 'p2pConnected') {
      final isGo = event['isGroupOwner'] as bool? ?? false;
      final goIp = event['groupOwnerIp'] as String? ?? '';
      _isWifiGroupOwner = isGo;
      if (!isGo && goIp.isNotEmpty) {
        await _rebindDiscoveryAfterNetworkChange(reason: 'P2P Client $goIp');
        await _connectTcp(goIp, meshTcpPort);
      }
    } else if (kind == 'p2pDisconnected') {
      if (_isWifiGroupOwner || _activeWifiGroupOwnerUsername != null) {
        _isWifiGroupOwner = false;
        _activeWifiGroupOwnerUsername = null;
        _wifiDirectSsid = null;
        _wifiDirectPassphrase = null;
        _wifiDirectGwIp = null;
        _appendEvent('Wi-Fi Direct Group dropped');
        if (_manualHotspotActive || _isSelfSosActive) {
          unawaited(
            _evaluateDynamicGroupOwnerElection(
              force: true,
              allowWhenNoWifiTransfer: true,
            ),
          );
        }
      }
    } else if (kind == 'bleCodedPeer') {
      final devId = event['deviceId'] as String? ?? '';
      final peerUser = event['username'] as String? ?? '';
      if (isPeerBlocked(peerUser)) return;
      final rssi = event['rssi'] as int? ?? -65;
      final phy = event['phy'] as String? ?? 'LE_CODED';
      _bleService.injectExternalBlePeer(
        deviceId: devId,
        username: peerUser,
        rssi: rssi,
        phy: phy,
      );
    } else if (kind == 'wifiAwarePeer') {
      final peerUser = (event['username'] as String? ?? '').trim().toLowerCase();
      final ip = (event['ip'] as String? ?? '').trim();
      final port = event['port'] as int? ?? meshTcpPort;
      if (peerUser.isEmpty ||
          peerUser == self.username ||
          isPeerBlocked(peerUser)) {
        return;
      }
      _mergeDiscoveredPeer(
        username: peerUser,
        displayName: peerUser,
        wifiAddress: ip.isNotEmpty ? ip : null,
        transportTag: 'Wi-Fi',
        tcpPort: port,
      );
      if (ip.isNotEmpty && _isValidIpv4(ip)) {
        _lockWifiPeer(peerUser, ip, port: port);
        unawaited(_connectTcp(ip, port));
      }
      _appendEvent(
        'Wi-Fi Aware NAN peer @$peerUser ${ip.isNotEmpty ? "($ip:$port)" : "discovered"}',
      );
      notifyListeners();
    }
  }

  Future<void> _startMdns(LocalAccount account) async {
    final fp = await CryptoService.fingerprintOf(account.publicKeyBase64);
    try {
      _lastMdnsIp = _localIp;
      final service = BonsoirService(
        name: 'MeshChat-${account.username}',
        type: mdnsServiceType,
        port: activeTcpPort,
        attributes: {
          'u': account.username,
          'n': account.displayName,
          'k': fp,
          't': account.shortTag,
        },
      );
      _bonsoirBroadcast = BonsoirBroadcast(service: service);
      await _bonsoirBroadcast!.ready.timeout(const Duration(seconds: 3));
      await _bonsoirBroadcast!.start().timeout(const Duration(seconds: 3));

      _bonsoirDiscovery = BonsoirDiscovery(type: mdnsServiceType);
      await _bonsoirDiscovery!.ready.timeout(const Duration(seconds: 3));
      _bonsoirDiscovery!.eventStream?.listen(
        (event) async {
          try {
            if (event.type == BonsoirDiscoveryEventType.discoveryServiceFound) {
              await event.service?.resolve(_bonsoirDiscovery!.serviceResolver);
            } else if (event.type ==
                BonsoirDiscoveryEventType.discoveryServiceResolved) {
              final resolved = event.service as ResolvedBonsoirService?;
              final host = resolved?.host;
              final attrs = resolved?.attributes ?? {};
              final username = attrs['u'] ?? '';
              final displayName = attrs['n'] ?? username;
              if (host != null &&
                  username.isNotEmpty &&
                  username != account.username &&
                  !isPeerBlocked(username)) {
                final port = resolved?.port ?? meshTcpPort;
                _mergeDiscoveredPeer(
                  username: username,
                  displayName: displayName,
                  wifiAddress: host,
                  keyFingerprint: attrs['k'] ?? '',
                  shortTagHint: attrs['t'] ?? '',
                  transportTag: 'Wi-Fi',
                  tcpPort: port,
                );
                _notifyNeighborInRange(username);
                notifyListeners();
                unawaited(_connectTcp(host, port));
              }
            }
          } catch (_) {}
        },
        onError: (_) {},
      );
      await _bonsoirDiscovery!.start().timeout(const Duration(seconds: 3));
    } catch (e) {
      _appendEvent('mDNS init warning: $e');
    }
  }

  Future<void> _startUdpBeaconListener() async {
    RawDatagramSocket? sock;
    for (final candidatePort in udpFallbackPorts) {
      try {
        sock = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          candidatePort,
          reuseAddress: true,
        );
        break;
      } catch (_) {}
    }
    if (sock == null) return;
    _boundUdpPort = sock.port;
    final boundSock = sock;
    try {
      boundSock.broadcastEnabled = true;
      try {
        boundSock.joinMulticast(InternetAddress(multicastGroup));
      } catch (_) {}
      _udpSocket = boundSock;
      boundSock.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          while (true) {
            Datagram? dg;
            try {
              dg = boundSock.receive();
            } catch (_) {
              break;
            }
            if (dg == null) break;
            try {
            final senderIp = dg.address.address;
            if (_localIps.contains(senderIp)) continue;
            final self = _account;
            if (self == null) continue;
            if (voiceCallEngine.tryIngestUdpDatagram(dg.data, senderIp, dg.port)) {
              continue;
            }
            final msg = utf8.decode(dg.data, allowMalformed: true);

            if (msg.startsWith('SOS_STOP|')) {
              final parts = msg.split('|');
              if (parts.length >= 2) {
                final sender = parts[1].trim().toLowerCase();
                if (sender.isNotEmpty &&
                    sender != self.username.toLowerCase() &&
                    !isPeerBlocked(sender)) {
                  _handleIncomingSosStop(sender);
                }
              }
              continue;
            }

            if (msg.startsWith('SOS|')) {
              final parts = msg.split('|');
              if (parts.length >= 9) {
                final alertId = parts[1].trim();
                final sender = parts[2].trim().toLowerCase();
                final name = parts[3].trim();
                final lat = double.tryParse(parts[4]) ?? 0.0;
                final lng = double.tryParse(parts[5]) ?? 0.0;
                final acc = double.tryParse(parts[6]) ?? 0.0;
                final alt = double.tryParse(parts[7]) ?? 0.0;
                final bat = int.tryParse(parts[8]) ?? 100;
                final ts = parts.length >= 10
                    ? (int.tryParse(parts[9]) ?? DateTime.now().millisecondsSinceEpoch)
                    : DateTime.now().millisecondsSinceEpoch;
                final scope = parts.length >= 11
                    ? SosScope.fromWire(parts[10])
                    : SosScope.publicAll;
                final targets = parts.length >= 12
                    ? parts[11]
                        .split(',')
                        .map((e) => e.trim().toLowerCase())
                        .where((e) => e.isNotEmpty)
                        .toList()
                    : const <String>[];
                if (sender.isNotEmpty &&
                    sender != self.username.toLowerCase() &&
                    !isPeerBlocked(sender)) {
                  unawaited(
                    _handleIncomingSosAlert(
                      self: self,
                      alertId: alertId.isNotEmpty ? alertId : '$sender:$ts',
                      senderUsername: sender,
                      senderDisplayName: name.isNotEmpty ? name : sender,
                      senderAvatarBase64: '',
                      lat: lat,
                      lng: lng,
                      accuracy: acc,
                      altitude: alt,
                      batteryPercent: bat,
                      timestampMs: ts,
                      viaPath: sender,
                      hopCount: 1,
                      sosScope: scope,
                      targetFriendIds: targets,
                    ),
                  );
                }
              }
              continue;
            }

            if (msg.startsWith('PEER_OFFLINE|')) {
              final parts = msg.split('|');
              if (parts.length >= 2) {
                final offlineUser = parts[1].trim().toLowerCase();
                if (offlineUser.isNotEmpty && offlineUser != self.username) {
                  unawaited(
                    _markPeerOffline(
                      offlineUser,
                      reason: 'PEER_OFFLINE UDP packet',
                    ),
                  );
                }
              }
              continue;
            }

            if (msg.startsWith('MESHCHAT_SIGNAL|')) {
              _handleIncomingUdpSignal(
                msg.substring('MESHCHAT_SIGNAL|'.length),
                senderIp,
                dg.port,
                self,
              );
              continue;
            }

            if (msg.startsWith('MESHCHAT_PKT|')) {
              try {
                final map = jsonDecode(msg.substring('MESHCHAT_PKT|'.length))
                    as Map<String, dynamic>;
                final pkt = MeshPacket.fromJson(map);
                if (pkt != null) {
                  _dispatchIncomingUdpMeshPacket(
                    self: self,
                    pkt: pkt,
                    senderIp: senderIp,
                    senderUdpPort: dg.port,
                  );
                }
              } catch (_) {}
              continue;
            }

            if (msg.startsWith('MESHCHAT_PRESENCE|')) {
              try {
                final map = jsonDecode(msg.substring('MESHCHAT_PRESENCE|'.length))
                    as Map<String, dynamic>;
                _handleIncomingUdpPresenceJson(
                  self: self,
                  map: map,
                  senderIp: senderIp,
                  senderUdpPort: dg.port,
                );
              } catch (_) {}
              continue;
            }

            if (msg.startsWith('{') && msg.endsWith('}')) {
              try {
                final map = jsonDecode(msg);
                if (map is Map<String, dynamic>) {
                  if (map['type'] == 'PRESENCE' && map['username'] != null) {
                    _handleIncomingUdpPresenceJson(
                      self: self,
                      map: map,
                      senderIp: senderIp,
                      senderUdpPort: dg.port,
                    );
                    continue;
                  }
                  final pkt = MeshPacket.fromJson(map);
                  if (pkt != null && pkt.senderId.isNotEmpty) {
                    _dispatchIncomingUdpMeshPacket(
                      self: self,
                      pkt: pkt,
                      senderIp: senderIp,
                      senderUdpPort: dg.port,
                    );
                    continue;
                  }
                }
              } catch (_) {}
            }

            if (msg.startsWith('MESHCHAT_BEACON|')) {
              final parts = msg.split('|');
              if (parts.length >= 3) {
                final username = parts[1].trim().toLowerCase();
                final displayName = parts[2].trim();
                final announcedIp = parts.length >= 4 ? parts[3].trim() : '';
                final advertisedTcpPort = parts.length >= 5
                    ? (int.tryParse(parts[4].trim()) ?? meshTcpPort)
                    : meshTcpPort;
                final advertisedDeviceId =
                    parts.length >= 6 ? parts[5].trim() : '';
                final advertisedTag =
                    parts.length >= 7 ? parts[6].trim().toUpperCase() : '';
                final advertisedUdpPort = parts.length >= 8
                    ? (int.tryParse(parts[7].trim()) ?? meshUdpPort)
                    : meshUdpPort;
                _applyUdpDiscoveredPeer(
                  self: self,
                  username: username,
                  displayName: displayName,
                  senderIp: senderIp,
                  announcedIp: announcedIp,
                  tcpPort: advertisedTcpPort,
                  udpPort: advertisedUdpPort,
                  deviceId: advertisedDeviceId,
                  shortTag: advertisedTag,
                );
              }
            }
            } catch (_) {}
          }
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  /// Replays packets captured natively by [MeshBackgroundService] while the
  /// Flutter UI was closed/swiped away so encrypted messages are decrypted cleanly
  /// and fresh incoming calls or SOS alerts activate immediately.
  Future<void> ingestBackgroundCachedPackets(
    List<Map<String, dynamic>> cachedItems,
  ) async {
    final self = _account;
    if (self == null || cachedItems.isEmpty) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final item in cachedItems) {
      try {
        final format = (item['packetFormat'] as String?) ?? '';
        final rawPayload = (item['rawPayload'] as String?) ?? '';
        final senderIp = (item['senderIp'] as String?) ?? '';
        final senderPort = (item['senderPort'] as num?)?.toInt() ?? meshUdpPort;
        final receivedAtMs = (item['receivedAtMs'] as num?)?.toInt() ?? nowMs;
        final kind = (item['kind'] as String?) ?? '';
        if (rawPayload.isEmpty) continue;

        if (format == 'mesh_pkt') {
          final decoded = jsonDecode(rawPayload);
          if (decoded is! Map) continue;
          final pkt = MeshPacket.fromJson(decoded.cast<String, dynamic>());
          if (pkt == null) continue;
          final isCallOffer = pkt.type == MeshPacketType.callOffer ||
              pkt.type == MeshPacketType.videoCallOffer;
          if (isCallOffer &&
              ((nowMs - receivedAtMs) > callInviteMaxAgeMs ||
                  (pkt.timestamp > 0 && (nowMs - pkt.timestamp) > callInviteMaxAgeMs))) {
            // Strictly drop stale call invites older than 25 seconds.
            continue;
          }
          await _processIncomingPacket(
            'bg_cache',
            pkt,
            directSocketIp: _isValidIpv4(senderIp) ? senderIp : null,
          );
        } else if (format == 'signal') {
          final sig = jsonDecode(rawPayload);
          if (sig is Map) {
            final sigType = sig['type'] as String? ?? '';
            final sigTs = (sig['timestamp'] as num?)?.toInt() ?? 0;
            final isCallSig =
                sigType == 'CALL_INVITE' || sigType == 'CALL_VIDEO_INVITE';
            if (isCallSig &&
                ((nowMs - receivedAtMs) > callInviteMaxAgeMs ||
                    (sigTs > 0 && (nowMs - sigTs) > callInviteMaxAgeMs))) {
              // Strictly drop stale call signals older than 25 seconds.
              continue;
            }
          }
          if ((nowMs - receivedAtMs) <= callInviteMaxAgeMs) {
            _handleIncomingUdpSignal(rawPayload, senderIp, senderPort, self);
          }
        } else if (format == 'sos_wire' && rawPayload.startsWith('SOS|')) {
          final parts = rawPayload.split('|');
          if (parts.length >= 9) {
            final alertId = parts[1].trim();
            final sender = parts[2].trim().toLowerCase();
            final name = parts[3].trim();
            final lat = double.tryParse(parts[4]) ?? 0.0;
            final lng = double.tryParse(parts[5]) ?? 0.0;
            final acc = double.tryParse(parts[6]) ?? 0.0;
            final alt = double.tryParse(parts[7]) ?? 0.0;
            final bat = int.tryParse(parts[8]) ?? 100;
            final ts = parts.length >= 10
                ? (int.tryParse(parts[9]) ?? receivedAtMs)
                : receivedAtMs;
            final scope = parts.length >= 11
                ? SosScope.fromWire(parts[10])
                : SosScope.publicAll;
            final targets = parts.length >= 12
                ? parts[11]
                    .split(',')
                    .map((e) => e.trim().toLowerCase())
                    .where((e) => e.isNotEmpty)
                    .toList()
                : const <String>[];
            if (sender.isNotEmpty &&
                sender != self.username.toLowerCase() &&
                !isPeerBlocked(sender)) {
              await _handleIncomingSosAlert(
                self: self,
                alertId: alertId.isNotEmpty ? alertId : '$sender:$ts',
                senderUsername: sender,
                senderDisplayName: name.isNotEmpty ? name : sender,
                senderAvatarBase64: '',
                lat: lat,
                lng: lng,
                accuracy: acc,
                altitude: alt,
                batteryPercent: bat,
                timestampMs: ts,
                viaPath: sender,
                hopCount: 1,
                sosScope: scope,
                targetFriendIds: targets,
              );
            }
          }
        } else if (format == 'sos_stop_wire' &&
            (kind == 'sos_stop' || rawPayload.startsWith('SOS_STOP|'))) {
          final parts = rawPayload.split('|');
          if (parts.length >= 2) {
            final sender = parts[1].trim().toLowerCase();
            if (sender.isNotEmpty && sender != self.username.toLowerCase()) {
              _handleIncomingSosStop(sender);
            }
          }
        }
      } catch (_) {}
    }
  }

  void _dispatchIncomingUdpMeshPacket({
    required LocalAccount self,
    required MeshPacket pkt,
    required String senderIp,
    required int senderUdpPort,
  }) {
    final normSender = pkt.senderId.trim().toLowerCase();
    final normSelf = self.username.trim().toLowerCase();
    if (normSender.isEmpty || normSender == normSelf || isPeerBlocked(normSender)) {
      return;
    }
    if (_router.hasSeenRecently(pkt.packetId) ||
        MeshRouter.hasVisitedNode(pkt, normSelf)) {
      return;
    }
    final resolvedIp = _isValidIpv4(senderIp)
        ? senderIp
        : (_isValidIpv4(pkt.senderIp) ? pkt.senderIp! : '');
    final peerTcpPort =
        pkt.senderTcpPort > 0 ? pkt.senderTcpPort : meshTcpPort;
    final peerUdpPort = pkt.senderUdpPort > 0
        ? pkt.senderUdpPort
        : (senderUdpPort > 0 ? senderUdpPort : meshUdpPort);
    if (resolvedIp.isNotEmpty && pkt.hopsTraversed <= 1) {
      _lockWifiPeer(
        normSender,
        resolvedIp,
        port: peerTcpPort,
        udpPort: peerUdpPort,
      );
      _mergeDiscoveredPeer(
        username: normSender,
        displayName: pkt.senderName.isNotEmpty ? pkt.senderName : normSender,
        wifiAddress: resolvedIp,
        publicKeyBase64: pkt.senderPublicKey,
        avatarBase64: pkt.senderAvatarBase64,
        transportTag: 'Wi-Fi',
        tcpPort: peerTcpPort,
        udpPort: peerUdpPort,
      );
    }
    final linkId =
        'udp:${resolvedIp.isNotEmpty ? resolvedIp : senderIp}:${senderUdpPort > 0 ? senderUdpPort : meshUdpPort}';
    final normTarget = pkt.receiverId.trim().toLowerCase();
    final isUrgentDirect = normTarget == normSelf ||
        pkt.hopsTraversed <= 1 ||
        pkt.type == MeshPacketType.sosAlert ||
        pkt.type == MeshPacketType.sosStop ||
        pkt.type == MeshPacketType.groupMsg ||
        pkt.type == MeshPacketType.callOffer ||
        pkt.type == MeshPacketType.videoCallOffer ||
        pkt.type == MeshPacketType.callAccept ||
        pkt.type == MeshPacketType.videoCallAccept ||
        pkt.type == MeshPacketType.ack ||
        pkt.type == MeshPacketType.typing ||
        pkt.type == MeshPacketType.msgRead;
    if (isUrgentDirect) {
      unawaited(_processIncomingPacket(linkId, pkt));
    } else {
      _enqueueRateLimitedRelay(fromLinkId: linkId, packet: pkt);
    }
  }

  void _handleIncomingUdpPresenceJson({
    required LocalAccount self,
    required Map<String, dynamic> map,
    required String senderIp,
    required int senderUdpPort,
  }) {
    final username =
        (map['username'] as String? ?? '').trim().toLowerCase();
    final displayName =
        (map['displayName'] as String? ?? username).trim();
    final announcedIp = (map['myIp'] as String? ?? map['ip'] as String? ?? '').trim();
    final tcpPort = (map['tcpPort'] as num?)?.toInt() ?? meshTcpPort;
    final udpPort = (map['udpPort'] as num?)?.toInt() ??
        (senderUdpPort > 0 ? senderUdpPort : meshUdpPort);
    final pubKey = (map['publicKeyBase64'] as String? ?? '').trim();
    final signingKey = (map['signingPublicKeyBase64'] as String? ?? '').trim();
    final deviceId = (map['deviceId'] as String? ?? '').trim();
    final shortTag = (map['shortTag'] as String? ?? '').trim().toUpperCase();
    _applyUdpDiscoveredPeer(
      self: self,
      username: username,
      displayName: displayName,
      senderIp: senderIp,
      announcedIp: announcedIp,
      tcpPort: tcpPort,
      udpPort: udpPort,
      publicKeyBase64: pubKey,
      signingPublicKeyBase64: signingKey,
      deviceId: deviceId,
      shortTag: shortTag,
    );
  }

  void _applyUdpDiscoveredPeer({
    required LocalAccount self,
    required String username,
    required String displayName,
    required String senderIp,
    required String announcedIp,
    int tcpPort = meshTcpPort,
    int udpPort = meshUdpPort,
    String publicKeyBase64 = '',
    String signingPublicKeyBase64 = '',
    String deviceId = '',
    String shortTag = '',
  }) {
    if (deviceId.isNotEmpty && username.isNotEmpty) {
      _peerElectionIds[username] = deviceId;
    }
    final effectiveIp = _isValidIpv4(senderIp)
        ? senderIp
        : (_isValidIpv4(announcedIp) ? announcedIp : '');
    if (username.isEmpty ||
        username == self.username.toLowerCase() ||
        isPeerBlocked(username) ||
        effectiveIp.isEmpty) {
      return;
    }
    final safeTcp = tcpPort > 0 ? tcpPort : meshTcpPort;
    final safeUdp = udpPort > 0 ? udpPort : meshUdpPort;
    final prevWifi = _lockedWifiPeers[username]?.ip;
    final firstWifi = prevWifi == null || prevWifi != effectiveIp;
    _mergeDiscoveredPeer(
      username: username,
      displayName: displayName.isNotEmpty ? displayName : username,
      wifiAddress: effectiveIp,
      publicKeyBase64: publicKeyBase64,
      shortTagHint: shortTag,
      transportTag: 'Wi-Fi',
      tcpPort: safeTcp,
      udpPort: safeUdp,
    );
    final hasTcp = _activeSockets.values
        .any((s) => !s.closed && s.remoteIp == effectiveIp);
    final nowReplyMs = DateTime.now().millisecondsSinceEpoch;
    final lastReply = _lastUdpReplyMs[effectiveIp] ?? 0;
    if (firstWifi) {
      _appendEvent(
        'Wi-Fi Peer spotted & locked: $displayName (@$username) @ $effectiveIp:$safeTcp (UDP $safeUdp)',
      );
    }
    if (firstWifi || (!hasTcp && nowReplyMs - lastReply > 1500)) {
      _lastUdpReplyMs[effectiveIp] = nowReplyMs;
      unawaited(_sendUdpBeaconToHost(effectiveIp, udpPort: safeUdp));
    }
    unawaited(_bleService.disconnectPeerBleGatt(username));
    unawaited(
      _upsertPeerReachability(
        username: username,
        displayName: displayName.isNotEmpty ? displayName : username,
        publicKey: publicKeyBase64,
        signingPublicKeyBase64: signingPublicKeyBase64,
        reachability: PeerReachability.directWifi,
        hopCount: 1,
        wifiIp: effectiveIp,
        tcpPort: safeTcp,
        udpPort: safeUdp,
        markAsFriend: false,
      ),
    );
    _notifyNeighborInRange(username);
    notifyListeners();
    if (!hasTcp) {
      unawaited(_connectTcp(effectiveIp, safeTcp));
    }
    if (_peersWithPendingOutbox.contains(username)) {
      unawaited(_flushPendingOutbox(onlyPeerId: username));
    }
  }

  List<int> _buildPresenceBeaconBytes(LocalAccount account) {
    final jsonStr = jsonEncode({
      'type': 'PRESENCE',
      'username': account.username,
      'displayName': account.displayName,
      'myIp': _localIp ?? '',
      'tcpPort': activeTcpPort,
      'udpPort': activeUdpPort,
      'publicKeyBase64': account.publicKeyBase64,
      'signingPublicKeyBase64': account.signingPublicKeyBase64,
      'deviceId': _localDeviceId,
      'shortTag': account.shortTag,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    return utf8.encode('MESHCHAT_PRESENCE|$jsonStr');
  }

  Future<void> _sendUdpBeaconToHost(
    String host, {
    int udpPort = meshUdpPort,
  }) async {
    final account = _account;
    final sock = _udpSocket;
    if (account == null || sock == null || !_isValidIpv4(host)) return;
    try {
      final payload = _buildPresenceBeaconBytes(account);
      sock.send(
        payload,
        InternetAddress(host),
        udpPort > 0 ? udpPort : meshUdpPort,
      );
    } catch (_) {}
  }

  void _handleIncomingUdpSignal(
    String rawJson,
    String senderIp,
    int senderUdpPort,
    LocalAccount self,
  ) {
    try {
      final map = jsonDecode(rawJson) as Map<String, dynamic>;
      final type = map['type'] as String? ?? '';
      final senderId = (map['senderId'] as String? ?? '').trim().toLowerCase();
      final receiverId = (map['receiverId'] as String? ?? '').trim().toLowerCase();
      if (senderId.isEmpty ||
          senderId == self.username ||
          isPeerBlocked(senderId) ||
          !_isValidIpv4(senderIp)) {
        return;
      }
      final senderTcpPort = (map['tcpPort'] as num?)?.toInt() ?? meshTcpPort;
      final peerCtrlUdpPort = (map['udpPort'] as num?)?.toInt() ?? meshUdpPort;
      _recordPeerHeartbeat(
        senderId,
        wifiIp: senderIp,
        tcpPort: senderTcpPort,
        udpPort: peerCtrlUdpPort,
      );
      if (receiverId.isNotEmpty && receiverId != self.username) return;

      _lockWifiPeer(
        senderId,
        senderIp,
        port: senderTcpPort,
        udpPort: peerCtrlUdpPort,
      );

      final senderName = (map['senderName'] as String? ?? senderId).trim();
      final callId = map['callId'] as String? ?? '';
      final udpAudioPort = (map['voiceUdpPort'] as num?)?.toInt() ??
          VoiceCallEngine.defaultVoiceUdpPort;
      final avatar = map['senderAvatarBase64'] as String? ?? '';

      if (type == 'CALL_INVITE' || type == 'CALL_VIDEO_INVITE') {
        final sigTs = (map['timestamp'] as num?)?.toInt() ?? 0;
        if (sigTs > 0 &&
            (DateTime.now().millisecondsSinceEpoch - sigTs) > callInviteMaxAgeMs) {
          _appendEvent('Dropped expired CALL_INVITE via UDP from @$senderId');
          return;
        }
        if (!_savedFriendUsernames.contains(senderId)) {
          _appendEvent('Blocked incoming call from unverified peer @$senderId');
          return;
        }
        final isVideo = type == 'CALL_VIDEO_INVITE' || (map['isVideo'] as bool? ?? false);
        if (callId.isNotEmpty) {
          final prev = _incomingCallReplyRoutes[callId];
          _incomingCallReplyRoutes[callId] = (
            tcpLinkId: prev?.tcpLinkId,
            udpIp: senderIp,
            udpPort: senderUdpPort > 0 ? senderUdpPort : meshUdpPort,
          );
        }
        _appendEvent(
          'Incoming ${isVideo ? "VIDEO" : "VOICE"} CALL_INVITE via UDP from @$senderId ($senderIp:${senderUdpPort > 0 ? senderUdpPort : meshUdpPort})',
        );
        voiceCallEngine.setIncomingRinging(
          callId: callId,
          peerUsername: senderId,
          peerDisplayName: senderName,
          peerAvatarBase64: avatar,
          peerIp: senderIp,
          peerUdpPort: udpAudioPort > 0
              ? udpAudioPort
              : VoiceCallEngine.defaultVoiceUdpPort,
          isVideoCall: isVideo,
          isBleFallback: false,
        );
        notifyListeners();
      } else if (type == 'CALL_ACCEPT' || type == 'CALL_VIDEO_ACCEPT') {
        final isVideo = type == 'CALL_VIDEO_ACCEPT' || (map['isVideo'] as bool? ?? false);
        _appendEvent('CALL_ACCEPT received via UDP from @$senderId ($senderIp)');
        unawaited(
          voiceCallEngine.startActiveCall(
            remoteIp: senderIp,
            remotePort: udpAudioPort > 0
                ? udpAudioPort
                : VoiceCallEngine.defaultVoiceUdpPort,
            isVideoCall: isVideo ? true : null,
            isBleFallback: false,
          ),
        );
        notifyListeners();
      } else if (type == 'CALL_DECLINE' || type == 'CALL_END') {
        if (callId.isNotEmpty) {
          _incomingCallReplyRoutes.remove(callId);
        }
        unawaited(
          PlatformBridge.cancelIncomingCallNotification(
            peerUsername: senderId,
            callId: callId.isNotEmpty ? callId : null,
          ),
        );
        unawaited(voiceCallEngine.endCall('Call ended by @$senderId'));
        notifyListeners();
      } else if (type == 'GROUP_CALL_INVITE') {
        final hopCount = (map['hopCount'] as num?)?.toInt() ?? 0;
        if (hopCount >= maxGroupCallHops) {
          return;
        }
        final groupId = (map['groupId'] as String? ?? '').trim();
        final groupName = (map['groupName'] as String? ?? 'Group Call').trim();
        if (groupId.isEmpty || callId.isEmpty) return;
        final dedupKey = '$callId:$senderId';
        if (_seenGroupCallKeys.contains(dedupKey)) return;
        _seenGroupCallKeys.add(dedupKey);
        if (_seenGroupCallKeys.length > 256) {
          _seenGroupCallKeys.remove(_seenGroupCallKeys.first);
        }
        final sigTs = (map['timestamp'] as num?)?.toInt() ?? 0;
        if (sigTs > 0 &&
            (DateTime.now().millisecondsSinceEpoch - sigTs) > callInviteMaxAgeMs) {
          return;
        }
        unawaited(() async {
          final group = await db.getGroup(self.username, groupId);
          if (group == null) return;
          final endpointIp = senderIp;
          final endpointPort = udpAudioPort > 0
              ? udpAudioPort
              : VoiceCallEngine.defaultVoiceUdpPort;
          final cur = voiceCallEngine.state;
          if (cur.phase == VoiceCallPhase.idle) {
            await voiceCallEngine.ensureSocketBound();
            voiceCallEngine.setGroupCallActive(
              callId: callId,
              groupId: groupId,
              groupName: group.groupName.isNotEmpty ? group.groupName : groupName,
              endpoints: [(ip: endpointIp, port: endpointPort)],
              statusNote: 'Group call active • Max $maxGroupCallHops hops',
            );
            notifyListeners();
          } else if (cur.isGroupCall && cur.groupId == groupId) {
            voiceCallEngine.updateGroupEndpoints(
              [(ip: endpointIp, port: endpointPort)],
            );
          }
          // Relay at most once more when strictly below maxGroupCallHops (2)
          if (hopCount + 1 < maxGroupCallHops) {
            final relayPayload = Map<String, dynamic>.from(map)
              ..['hopCount'] = hopCount + 1;
            for (final member in MeshGroup.sanitizeMembers(group.members)) {
              if (member == self.username.toLowerCase() || member == senderId) {
                continue;
              }
              final target = _resolvePeerDirectTarget(member);
              if (target != null && _isValidIpv4(target.ip)) {
                unawaited(
                  _sendUdpSignal(
                    target.ip,
                    relayPayload,
                    port: target.udpPort,
                  ),
                );
              }
            }
          }
        }());
      } else if (type == 'GROUP_CALL_END') {
        final hopCount = (map['hopCount'] as num?)?.toInt() ?? 0;
        if (hopCount >= maxGroupCallHops) return;
        final groupId = (map['groupId'] as String? ?? '').trim();
        final dedupKey = 'end:$callId:$senderId';
        if (_seenGroupCallKeys.contains(dedupKey)) return;
        _seenGroupCallKeys.add(dedupKey);
        if (_seenGroupCallKeys.length > 256) {
          _seenGroupCallKeys.remove(_seenGroupCallKeys.first);
        }
        final cur = voiceCallEngine.state;
        if (cur.isGroupCall &&
            (cur.callId == callId ||
                (groupId.isNotEmpty && cur.groupId == groupId))) {
          unawaited(voiceCallEngine.endCall('Group call ended by @$senderId'));
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> _sendUdpSignal(
    String targetIp,
    Map<String, dynamic> payload, {
    int port = meshUdpPort,
  }) async {
    await _ensurePersistentListenersAlive();
    final sock = _udpSocket;
    if (sock == null || !_isValidIpv4(targetIp)) return;
    try {
      final bytes = utf8.encode('MESHCHAT_SIGNAL|${jsonEncode(payload)}');
      sock.send(bytes, InternetAddress(targetIp), port > 0 ? port : meshUdpPort);
    } catch (_) {}
  }

  Future<void> _sendUdpPresenceBeacon() async {
    final account = _account;
    final sock = _udpSocket;
    if (account == null || sock == null) return;
    await _refreshLocalIps();
    final payload = _buildPresenceBeaconBytes(account);

    final targets = <String>{
      multicastGroup,
      '10.42.0.1',
      '10.42.0.255',
      '192.168.43.1',
      '192.168.43.255',
      '192.168.49.1',
      '192.168.49.255',
      '192.168.137.1',
      '192.168.137.255',
      '192.168.0.255',
      '192.168.1.255',
      '255.255.255.255',
    };
    for (final locked in _lockedWifiPeers.values) {
      targets.add(locked.ip);
    }
    for (final session in _activeSockets.values) {
      if (_isValidIpv4(session.remoteIp)) {
        targets.add(session.remoteIp);
      }
    }
    for (final ip in _localIps) {
      if (!ip.contains('.')) continue;
      final prefix = ip.substring(0, ip.lastIndexOf('.'));
      targets.add('$prefix.1');
      targets.add('$prefix.255');
    }
    if (Platform.isLinux) {
      targets.addAll(await _readLinuxHotspotArpPeers());
    }

    for (final host in targets) {
      if (_localIps.contains(host)) continue;
      try {
        sock.send(payload, InternetAddress(host), meshUdpPort);
      } catch (_) {}
    }
  }

  Future<void> _probeSubnetGatewaysTcp() async {
    for (final locked in _lockedWifiPeers.values) {
      if (!_activeSockets.values.any((s) => !s.closed && s.remoteIp == locked.ip)) {
        unawaited(_connectTcp(locked.ip, locked.port));
      }
    }
    for (final ip in _localIps) {
      if (!ip.contains('.')) continue;
      final prefix = ip.substring(0, ip.lastIndexOf('.'));
      final gw = '$prefix.1';
      if (gw != ip &&
          (prefix == '10.42.0' ||
              prefix.startsWith('192.168.') ||
              prefix.startsWith('10.') ||
              prefix.startsWith('172.'))) {
        unawaited(_connectTcp(gw, meshTcpPort));
      }
    }
    if (Platform.isLinux) {
      for (final clientIp in await _readLinuxHotspotArpPeers()) {
        if (!_localIps.contains(clientIp)) {
          unawaited(_connectTcp(clientIp, meshTcpPort));
        }
      }
    }
  }

  Future<List<String>> _readLinuxHotspotArpPeers() async {
    final ips = <String>[];
    try {
      final file = File('/proc/net/arp');
      if (!await file.exists()) return ips;
      final lines = await file.readAsLines();
      for (final line in lines.skip(1)) {
        final cols = line.trim().split(RegExp(r'\s+'));
        if (cols.length >= 3 &&
            cols[2] != '0x0' &&
            _isValidIpv4(cols[0]) &&
            (cols[0].startsWith('10.') ||
                cols[0].startsWith('192.168.') ||
                cols[0].startsWith('172.'))) {
          ips.add(cols[0]);
        }
      }
    } catch (_) {}
    return ips;
  }

  Future<void> _startTcpServer() async {
    if (_serverSocket != null) return;
    for (final candidatePort in tcpFallbackPorts) {
      try {
        _serverSocket = await ServerSocket.bind(
          InternetAddress.anyIPv4,
          candidatePort,
          shared: true,
        );
        _boundTcpPort = _serverSocket!.port;
        _serverSocket!.listen(_handleSocket, onError: (_) {});
        _appendEvent('Persistent TCP server listening on 0.0.0.0:$_boundTcpPort');
        return;
      } catch (_) {}
    }
    _appendEvent('TCP bind warning: could not bind fallback ports');
  }

  Future<bool> _connectTcp(String host, int port) async {
    if (!_isValidIpv4(host)) return false;
    if (_activeSockets.values.any((s) => !s.closed && s.remoteIp == host)) {
      return true;
    }
    // Cap concurrent outbound TCP connects per peer IP to 1 to prevent 3+ node storms.
    if (_inFlightTcpHosts.contains(host)) return false;
    final key = '$host:$port';
    if (_inFlightTcpConnects.contains(key)) return false;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastAttempt = _lastTcpAttemptMs[key] ?? 0;
    if (nowMs - lastAttempt < 2000) return false;
    _lastTcpAttemptMs[key] = nowMs;
    _inFlightTcpConnects.add(key);
    _inFlightTcpHosts.add(host);
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 3),
      );
      _handleSocket(socket);
      return true;
    } catch (_) {
      return false;
    } finally {
      _inFlightTcpConnects.remove(key);
      _inFlightTcpHosts.remove(host);
    }
  }

  Future<void> _connectTcpAndWaitRoute(
    String host,
    String targetPeerId, {
    int port = meshTcpPort,
  }) async {
    final ok = await _connectTcp(host, port > 0 ? port : meshTcpPort);
    if (!ok) return;
    // Give the TCP HELLO exchange up to 1.2s so public key & route resolve smoothly
    for (var i = 0; i < 12; i++) {
      if (_router.resolveOutboundLinks(targetPeerId: targetPeerId).isNotEmpty) {
        return;
      }
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  void _handleSocket(Socket socket) {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}

    final remoteIp = socket.remoteAddress.address;
    final linkId = '$remoteIp:${socket.remotePort}';
    // Cap to 1 active TCP session per peer IP so 3+ devices never duplicate connections.
    final staleLinks = _activeSockets.entries
        .where((e) => e.key != linkId && e.value.remoteIp == remoteIp)
        .map((e) => e.key)
        .toList();
    for (final oldLink in staleLinks) {
      final oldSession = _activeSockets.remove(oldLink);
      if (oldSession != null) {
        oldSession.closed = true;
        try {
          oldSession.socket.destroy();
        } catch (_) {}
      }
    }
    final session = _SocketSession(
      linkId: linkId,
      socket: socket,
      remoteIp: remoteIp,
    );
    _activeSockets[linkId] = session;

    final buffer = BytesBuilder(copy: false);
    int? expectedLength;

    _sendHelloToLink(linkId);

    socket.listen(
      (chunk) {
        try {
        buffer.add(chunk);
        final decodedPackets = <MeshPacket>[];

        while (true) {
          final bytes = buffer.toBytes();
          if (expectedLength == null) {
            if (bytes.length < 4) break;
            expectedLength = ByteData.sublistView(
              Uint8List.fromList(bytes.sublist(0, 4)),
            ).getInt32(0, Endian.big);
            if (expectedLength! <= 0 ||
                expectedLength! > MeshPacket.maxFrameBytes) {
              session.closed = true;
              socket.destroy();
              return;
            }
            final remaining = bytes.sublist(4);
            buffer.clear();
            buffer.add(remaining);
          } else {
            if (bytes.length < expectedLength!) break;
            final frame = bytes.sublist(0, expectedLength!);
            final remaining = bytes.sublist(expectedLength!);
            buffer.clear();
            buffer.add(remaining);
            expectedLength = null;

            final packet = MeshPacket.fromJsonBytes(frame);
            if (packet != null) {
              decodedPackets.add(packet);
            }
          }
        }

        // Direct local packets & real-time media process on socket queue;
        // multi-hop relay / crowd traffic passes through the bounded 50 pkt/s queue.
        final selfUser = _account?.username.trim().toLowerCase() ?? '';
        for (final packet in decodedPackets) {
          final normTarget = packet.receiverId.trim().toLowerCase();
          final isDirectOrSession = packet.type == MeshPacketType.hello ||
              packet.type == MeshPacketType.heartbeat ||
              packet.type == MeshPacketType.peerOffline ||
              packet.type == MeshPacketType.voicePcm ||
              packet.type == MeshPacketType.videoFrame ||
              (selfUser.isNotEmpty && normTarget == selfUser) ||
              (packet.hopsTraversed <= 1 &&
                  (packet.type == MeshPacketType.presence ||
                      packet.type == MeshPacketType.presencePing ||
                      packet.type == MeshPacketType.sosAlert ||
                      packet.type == MeshPacketType.sosStop ||
                      packet.type == MeshPacketType.groupMsg ||
                      packet.type == MeshPacketType.groupCreate ||
                      packet.type == MeshPacketType.groupDelete));
          if (isDirectOrSession) {
            session.queue = session.queue
                .then((_) => _processIncomingPacket(linkId, packet))
                .catchError((_) {});
          } else {
            if (_router.hasSeenRecently(packet.packetId) ||
                MeshRouter.hasVisitedNode(packet, selfUser)) {
              continue;
            }
            _enqueueRateLimitedRelay(fromLinkId: linkId, packet: packet);
          }
        }
        } catch (_) {}
      },
      onDone: () => _onSocketClosed(linkId),
      onError: (_) => _onSocketClosed(linkId),
      cancelOnError: true,
    );
  }

  Future<void> _onSocketClosed(String linkId) async {
    final session = _activeSockets.remove(linkId);
    if (session != null) {
      session.closed = true;
    }
    final brokenTracks = _pendingAckTracks.values
        .where((t) => t.nextHopLinkId == linkId)
        .toList();
    final hadRoute = _router.directLinks.any((d) => d.linkId == linkId) ||
        _router.allRoutes.any((r) => r.nextHopLinkId == linkId);
    final updatedRoutes = _router.unregisterLink(linkId);
    if (hadRoute) {
      await _syncRoutesToDb(updatedRoutes);
    }
    for (final track in brokenTracks) {
      _pendingAckTimers.remove(track.packetId)?.cancel();
      _pendingAckTracks.remove(track.packetId);
      unawaited(_handleAckTimeoutOrBrokenLink(track));
    }
    if (hadRoute) {
      notifyListeners();
    }
  }

  Future<void> _sendHelloToLink(String linkId) async {
    final self = _account;
    if (self == null) return;
    final hello = _router.buildHelloPacket(
      localUsername: self.username,
      localDisplayName: self.displayName,
      localPublicKey: self.publicKeyBase64,
      localAvatarBase64: self.avatarBase64,
      localIp: _localIp,
      hopLimit: _settings.hopLimit,
    );
    var enriched = hello.copyWith(
      senderTcpPort: activeTcpPort,
      senderUdpPort: activeUdpPort,
      metadataJson: jsonEncode({
        'myIp': _localIp ?? '',
        'tcpPort': activeTcpPort,
        'udpPort': activeUdpPort,
        'clusterHost': isWifiClusterHost,
        'clusterFull': isWifiClusterFull,
        'clusterClients': connectedWifiClusterClientCount,
        'maxClients': maxClusterClients,
        'ssid': _wifiDirectSsid ?? '',
      }),
    );
    enriched = await _signPacket(self, enriched);
    _sendFrame(linkId, enriched.toJsonBytes());
  }

  Future<void> _broadcastHelloToAll() async {
    for (final linkId in _activeSockets.keys.toList()) {
      await _sendHelloToLink(linkId);
    }
  }

  bool _sendFrame(String linkId, List<int> payload) {
    final session = _activeSockets[linkId];
    if (session == null || session.closed) return false;
    final header = Uint8List(4);
    ByteData.sublistView(header).setInt32(0, payload.length, Endian.big);
    try {
      session.socket.add(header);
      session.socket.add(payload);
      return true;
    } catch (_) {
      session.closed = true;
      _activeSockets.remove(linkId);
      unawaited(_onSocketClosed(linkId));
      return false;
    }
  }

  String? _extractIpFromLinkId(String linkId) {
    final sockIp = _activeSockets[linkId]?.remoteIp;
    if (sockIp != null && _isValidIpv4(sockIp)) return sockIp;
    if (linkId.startsWith('udp:')) {
      final rest = linkId.substring(4);
      final colon = rest.indexOf(':');
      final ip = colon > 0 ? rest.substring(0, colon) : rest;
      if (_isValidIpv4(ip)) return ip;
    } else if (!linkId.startsWith('ble:') && linkId.contains(':')) {
      final ip = linkId.split(':').first;
      if (_isValidIpv4(ip)) return ip;
    }
    return null;
  }

  Future<bool> _directTcpSendPacket(
    String ip,
    int tcpPort,
    List<int> payload,
  ) async {
    if (!_isValidIpv4(ip)) return false;
    final port = tcpPort > 0 ? tcpPort : meshTcpPort;
    Socket? sock;
    try {
      sock = await Socket.connect(
        ip,
        port,
        timeout: const Duration(seconds: 2),
      );
      try {
        sock.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}
      final header = Uint8List(4);
      ByteData.sublistView(header).setInt32(0, payload.length, Endian.big);
      sock.add(header);
      sock.add(payload);
      await sock.flush().timeout(const Duration(seconds: 2));
      await sock.close().timeout(const Duration(milliseconds: 500));
      return true;
    } catch (_) {
      try {
        sock?.destroy();
      } catch (_) {}
      return false;
    }
  }

  Future<bool> _sendUdpPacketToHost(
    String ip,
    MeshPacket packet, {
    int udpPort = meshUdpPort,
  }) async {
    await _ensurePersistentListenersAlive();
    final sock = _udpSocket;
    if (sock == null || !_isValidIpv4(ip)) return false;
    try {
      final raw = utf8.encode('MESHCHAT_PKT|${jsonEncode(packet.toJson())}');
      if (raw.length > 60000) return false;
      final sent = sock.send(
        raw,
        InternetAddress(ip),
        udpPort > 0 ? udpPort : meshUdpPort,
      );
      return sent > 0;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _sendPacketToDirectTarget(
    String peerId,
    MeshPacket packet, {
    PeerContact? peerHint,
    String? fallbackIp,
    bool includeUdp = true,
  }) async {
    final resolved = _resolvePeerDirectTarget(peerId, peerHint: peerHint);
    final ip = resolved?.ip ??
        ((fallbackIp != null && _isValidIpv4(fallbackIp)) ? fallbackIp : null);
    if (ip == null) return false;
    final tcpPort = resolved?.tcpPort ?? meshTcpPort;
    final udpPort = resolved?.udpPort ?? meshUdpPort;
    final frameBytes = packet.toJsonBytes();

    final tcpFuture = _directTcpSendPacket(ip, tcpPort, frameBytes);
    final udpFuture = includeUdp
        ? _sendUdpPacketToHost(ip, packet, udpPort: udpPort)
        : Future<bool>.value(false);
    final results = await Future.wait<bool>([tcpFuture, udpFuture]);
    return results[0] || results[1];
  }

  Future<void> _dispatchForwardDecision({
    required LocalAccount self,
    required MeshPacket packet,
    required ForwardPacketDecision decision,
    required bool isEphemeral,
    required bool isBroadcastOrGroup,
    required String? bleOriginDeviceId,
    required Set<String> exclBleDevices,
  }) async {
    final bytes = decision.forwardedPacket.toJsonBytes();
    var anyTcpForwarded = false;
    for (final targetLink in decision.targetLinkIds) {
      if (_sendFrame(targetLink, bytes)) anyTcpForwarded = true;
    }
    if (!anyTcpForwarded &&
        !isEphemeral &&
        packet.receiverId.isNotEmpty &&
        packet.receiverId != MeshPacket.broadcastTarget &&
        packet.receiverId != 'ALL' &&
        _resolvePeerDirectTarget(packet.receiverId) != null) {
      anyTcpForwarded = await _sendPacketToDirectTarget(
        packet.receiverId,
        decision.forwardedPacket,
      );
    }
    if (_bleService.activeBleOnlyDeviceIds.any((id) => id != bleOriginDeviceId) &&
        !isEphemeral &&
        (isBroadcastOrGroup || !anyTcpForwarded)) {
      await _bleService.broadcastRawFrameToBleOnlyPeers(
        {'t': 'mesh_pkt', 'pkt': decision.forwardedPacket.toJson()},
        excludeUsernames: decision.forwardedPacket.visitedNodes
            .map((e) => e.toLowerCase())
            .toSet(),
        excludeDeviceIds: exclBleDevices,
      );
    }
    if (packet.type == MeshPacketType.routeRep) {
      unawaited(_syncRoutesToDb(_router.allRoutes));
    }
    if (packet.type == MeshPacketType.sosAlert ||
        packet.type == MeshPacketType.sosStop) {
      if (packet.type == MeshPacketType.sosAlert) {
        _emitWakeupPulseForFlag(wakeFlagSos, durationMs: 6000);
      }
      unawaited(_internetSosBridge.publishSosPacket(packet));
    }
    if (MeshRouter.isHeavyMediaPacket(packet.type)) {
      _relayedMediaBytesInBurst += bytes.length;
      if (_relayedMediaBytesInBurst >= mediaRelayBurstLimitBytes) {
        _mediaRelayCooldownUntilMs =
            DateTime.now().millisecondsSinceEpoch + mediaRelayCooldownMs;
        _relayedMediaBytesInBurst = 0;
        _appendEvent(
          'Relayed 50 MB media segment — resting 20s so neighbor node continues',
        );
      }
    }
    if (!isEphemeral) {
      _packetsRelayed++;
      _appendEvent(
        'Relay: @${packet.senderId} -> @${packet.receiverId} (Hop=${decision.forwardedPacket.hopCount})',
      );
      notifyListeners();
    }
  }

  Future<void> _processIncomingPacket(
    String fromLinkId,
    MeshPacket packet, {
    int linkRssiDbm = -50,
    String? directSocketIp,
  }) async {
    try {
      await _processIncomingPacketGuarded(
        fromLinkId,
        packet,
        linkRssiDbm: linkRssiDbm,
        directSocketIp: directSocketIp,
      );
    } catch (_) {}
  }

  Future<void> _processIncomingPacketGuarded(
    String fromLinkId,
    MeshPacket packet, {
    int linkRssiDbm = -50,
    String? directSocketIp,
  }) async {
    final self = _account;
    if (self == null) return;
    if (packet.senderId.isNotEmpty && isPeerBlocked(packet.senderId)) {
      return;
    }
    // Enforce strict packet deduplication BEFORE echoing/forwarding across 3+ nodes.
    if (packet.type != MeshPacketType.hello &&
        packet.type != MeshPacketType.heartbeat &&
        packet.type != MeshPacketType.peerOffline &&
        packet.packetId.isNotEmpty &&
        _router.hasSeenRecently(packet.packetId)) {
      return;
    }

    final isBleOrigin = fromLinkId.startsWith('ble:');
    final bleOriginDeviceId = isBleOrigin ? fromLinkId.substring(4) : null;
    final socketRemoteIp =
        (directSocketIp != null && _isValidIpv4(directSocketIp))
            ? directSocketIp
            : _extractIpFromLinkId(fromLinkId);
    if (packet.type == MeshPacketType.peerOffline) {
      if (packet.senderId.isNotEmpty && packet.senderId != self.username) {
        await _markPeerOffline(
          packet.senderId,
          reason: isBleOrigin ? 'PEER_OFFLINE BLE packet' : 'PEER_OFFLINE TCP packet',
        );
      }
      return;
    }

    if (packet.type != MeshPacketType.heartbeat &&
        !await _verifyIncomingPacketSignature(self, packet)) {
      return;
    }

    if (packet.senderDeviceId.isNotEmpty && packet.senderId != self.username) {
      _peerElectionIds[packet.senderId.toLowerCase()] = packet.senderDeviceId;
    }

    if (packet.senderId.isNotEmpty && packet.senderId != self.username) {
      final normSender = packet.senderId.trim().toLowerCase();
      final validSocketIp = (!isBleOrigin &&
              packet.hopsTraversed <= 1 &&
              socketRemoteIp != null &&
              _isValidIpv4(socketRemoteIp))
          ? socketRemoteIp
          : null;
      _recordPeerHeartbeat(
        packet.senderId,
        wifiIp: validSocketIp,
        bleDeviceId: (isBleOrigin && packet.hopsTraversed <= 1)
            ? bleOriginDeviceId
            : null,
        tcpPort: packet.senderTcpPort > 0 ? packet.senderTcpPort : null,
        udpPort: packet.senderUdpPort > 0 ? packet.senderUdpPort : null,
      );
      if (validSocketIp != null && directSocketIp != null) {
        _lockWifiPeer(
          packet.senderId,
          validSocketIp,
          port: packet.senderTcpPort > 0 ? packet.senderTcpPort : meshTcpPort,
          udpPort: packet.senderUdpPort > 0 ? packet.senderUdpPort : meshUdpPort,
        );
      }
      if (_peersWithPendingOutbox.contains(normSender)) {
        unawaited(_flushPendingOutbox(onlyPeerId: normSender));
      }
    }

    if (packet.type == MeshPacketType.heartbeat) {
      return;
    }

    final pendingRelayTimer = _probabilisticRelayTimers.remove(packet.packetId);
    if (pendingRelayTimer != null) {
      pendingRelayTimer.cancel();
      _appendEvent(
        'Turn-taking: neighbor already relayed ${packet.packetId} — skipping duplicate',
      );
      return;
    }

    final isEphemeral = packet.type == MeshPacketType.voicePcm ||
        packet.type == MeshPacketType.videoFrame ||
        packet.type == MeshPacketType.typing ||
        packet.type == MeshPacketType.peerGpsSync;

    var canRelay = true;
    var allowBulkMedia = true;
    if (!isEphemeral) {
      final budgetStatus = await _evaluateRelayBudgetAndBattery();
      canRelay = budgetStatus.canRelay;
      allowBulkMedia = budgetStatus.allowBulkMedia;
    }

    final decision = _router.handleIncomingPacket(
      fromLinkId: fromLinkId,
      packet: packet,
      localUsername: self.username,
      meshExtenderEnabled: _settings.meshExtenderEnabled,
      canRelayForBattery: canRelay,
      allowBulkMediaRelay: allowBulkMedia,
      maxConfiguredHops: _settings.hopLimit,
      linkRssiDbm: linkRssiDbm,
      savedFriendUsernames: _savedFriendUsernames,
    );

    final isBroadcastOrGroup = MeshRouter.isBroadcastOrGroupType(packet);
    final exclBleDevices = <String>{
      if (bleOriginDeviceId != null) bleOriginDeviceId,
    };

    if (decision is HelloProcessedDecision) {
      final helloMeta = _decodeMetadata(packet.metadataJson);
      final goClusterFull = helloMeta['clusterFull'] == true ||
          ((helloMeta['clusterClients'] as num?)?.toInt() ?? 0) >=
              maxClusterClients;
      final goSsid = (helloMeta['ssid'] as String?) ?? '';
      if (goClusterFull && packet.senderId != self.username) {
        final exp = DateTime.now().millisecondsSinceEpoch + 60000;
        _fullClusterGoExpiryMs[packet.senderId.toLowerCase()] = exp;
        if (goSsid.isNotEmpty) {
          _fullClusterGoExpiryMs[goSsid] = exp;
        }
        _appendEvent(
          'Cluster @${packet.senderId} at $maxClusterClients-client cap — routing new nodes to secondary cluster via $clusterBridgeModeLabel',
        );
      }
      final metaIp = (helloMeta['myIp'] as String?)?.trim();
      final remoteIp = (!isBleOrigin &&
              socketRemoteIp != null &&
              _isValidIpv4(socketRemoteIp))
          ? socketRemoteIp
          : (!isBleOrigin && _isValidIpv4(metaIp)
              ? metaIp
              : (!isBleOrigin ? packet.senderIp : null));
      final helloTcpPort = ((helloMeta['tcpPort'] as num?)?.toInt() ?? 0) > 0
          ? (helloMeta['tcpPort'] as num).toInt()
          : (packet.senderTcpPort > 0 ? packet.senderTcpPort : meshTcpPort);
      final helloUdpPort = ((helloMeta['udpPort'] as num?)?.toInt() ?? 0) > 0
          ? (helloMeta['udpPort'] as num).toInt()
          : (packet.senderUdpPort > 0 ? packet.senderUdpPort : meshUdpPort);
      if (packet.senderId != self.username) {
        if (!isBleOrigin && remoteIp != null && _isValidIpv4(remoteIp)) {
          _lockWifiPeer(
            packet.senderId,
            remoteIp,
            port: helloTcpPort,
            udpPort: helloUdpPort,
          );
          unawaited(_bleService.disconnectPeerBleGatt(packet.senderId));
          _mergeDiscoveredPeer(
            username: packet.senderId,
            displayName: packet.senderName,
            wifiAddress: remoteIp,
            publicKeyBase64: packet.senderPublicKey,
            avatarBase64: packet.senderAvatarBase64,
            transportTag: 'Wi-Fi',
            tcpPort: helloTcpPort,
            udpPort: helloUdpPort,
          );
        } else if (isBleOrigin) {
          _mergeDiscoveredPeer(
            username: packet.senderId,
            displayName: packet.senderName,
            bleDeviceId: bleOriginDeviceId,
            publicKeyBase64: packet.senderPublicKey,
            avatarBase64: packet.senderAvatarBase64,
            transportTag: 'BLE',
            tcpPort: 0,
            udpPort: 0,
          );
        }
      }
      await _syncRoutesToDb(
        decision.activeRoutes,
        markDirectAsFriends: false,
      );
      if (packet.senderId.isNotEmpty) {
        _completeRouteWaiters(packet.senderId);
      }
      for (final adv in packet.routes) {
        if (adv.peerId.isNotEmpty) _completeRouteWaiters(adv.peerId);
      }
      if (decision.topologyChanged) {
        _appendEvent('Routes updated (${decision.activeRoutes.length} reachable)');
        await _broadcastHelloToAll();
        for (final buffered in _router.drainStoreAndForwardForNewLink(fromLinkId)) {
          if (isBleOrigin && bleOriginDeviceId != null) {
            unawaited(
              _bleService.sendJsonFrame(
                bleOriginDeviceId,
                {'t': 'mesh_pkt', 'pkt': buffered.toJson()},
                allowConnect: true,
              ),
            );
          } else {
            _sendFrame(fromLinkId, buffered.toJsonBytes());
          }
        }
        if (Platform.isAndroid && _settings.offlineGpsEnabled && _latestOwnGps != null) {
          unawaited(syncOwnGpsToMesh(force: true));
        }
      }
      // Always flush queued outbox + relays immediately upon HELLO handshake
      await _flushPendingOutbox(
        onlyPeerId: decision.topologyChanged ? null : packet.senderId,
      );
      await _flushPendingRelayQueue();
      if (packet.senderId.isNotEmpty) {
        _notifyNeighborInRange(packet.senderId);
      }
    } else if (decision is DeliverToLocalDecision) {
      await _handleLocalDelivery(self, decision.packet, fromLinkId);
      if (isEphemeral) {
        if (decision.packet.type == MeshPacketType.typing) {
          notifyListeners();
        }
        return;
      }
      // Bridge Relay: forward broadcast/group/presence to BLE-only peers when
      // Wi-Fi Router returned DeliverToLocalDecision because no other TCP links existed.
      final heavyMedia = MeshRouter.isHeavyMediaPacket(packet.type);
      var effectiveMax =
          MeshRouter.resolveEffectiveMaxHops(packet, _settings.hopLimit);
      if (heavyMedia &&
          (effectiveMax == null || effectiveMax > MeshRouter.maxHeavyMediaHops)) {
        effectiveMax = MeshRouter.maxHeavyMediaHops;
      }
      if (!heavyMedia &&
          isBroadcastOrGroup &&
          packet.type != MeshPacketType.routeReq &&
          _settings.meshExtenderEnabled &&
          canRelay &&
          (effectiveMax == null || packet.hopCount < effectiveMax) &&
          !MeshRouter.hasVisitedNode(packet, self.username) &&
          _bleService.activeBleOnlyDeviceIds.any((id) => id != bleOriginDeviceId)) {
        final normSelf = self.username.trim().toLowerCase();
        final forwarded = packet.copyWith(
          hopCount: packet.hopCount + 1,
          visitedNodes: [...packet.visitedNodes, normSelf],
          pathTrace: [...packet.effectivePathTrace, normSelf],
        );
        await _bleService.broadcastRawFrameToBleOnlyPeers(
          {'t': 'mesh_pkt', 'pkt': forwarded.toJson()},
          excludeUsernames:
              forwarded.visitedNodes.map((e) => e.toLowerCase()).toSet(),
          excludeDeviceIds: exclBleDevices,
        );
      }
    } else if (decision is ForwardPacketDecision) {
      if (isBroadcastOrGroup && packet.type != MeshPacketType.routeReq) {
        await _handleLocalDelivery(self, packet, fromLinkId);
      }
      final shouldJitter = !isEphemeral &&
          packet.type != MeshPacketType.routeRep &&
          packet.type != MeshPacketType.ack &&
          packet.type != MeshPacketType.pingCheck &&
          (_activeSockets.length > 1 || isBroadcastOrGroup) &&
          _probabilisticRelayTimers.length < 300;
      if (shouldJitter) {
        final delayMs = (packet.type == MeshPacketType.sosAlert ||
                packet.type == MeshPacketType.sosStop)
            ? _rand.nextInt(35)
            : (50 + _rand.nextInt(251));
        _probabilisticRelayTimers[packet.packetId]?.cancel();
        _probabilisticRelayTimers[packet.packetId] = Timer(
          Duration(milliseconds: delayMs),
          () {
            _probabilisticRelayTimers.remove(packet.packetId);
            if (!_isRunning) return;
            unawaited(
              _dispatchForwardDecision(
                self: self,
                packet: packet,
                decision: decision,
                isEphemeral: isEphemeral,
                isBroadcastOrGroup: isBroadcastOrGroup,
                bleOriginDeviceId: bleOriginDeviceId,
                exclBleDevices: exclBleDevices,
              ),
            );
          },
        );
      } else {
        await _dispatchForwardDecision(
          self: self,
          packet: packet,
          decision: decision,
          isEphemeral: isEphemeral,
          isBroadcastOrGroup: isBroadcastOrGroup,
          bleOriginDeviceId: bleOriginDeviceId,
          exclBleDevices: exclBleDevices,
        );
        if (isEphemeral) return;
      }
    } else if (decision is RelayBlockedDecision) {
      if (decision.missingRouteTargetPeerId != null &&
          decision.missingRouteTargetPeerId!.isNotEmpty) {
        final missing = decision.missingRouteTargetPeerId!;
        unawaited(
          _sendRouteErrUpstream(
            self,
            fromLinkId: fromLinkId,
            targetPeerId: missing,
            originPeerId: packet.senderId,
          ),
        );
        unawaited(discoverRouteToPeer(missing));
      }
      if (!isEphemeral) {
        if (decision.storedForForward &&
            !MeshRouter.isHeavyMediaPacket(packet.type)) {
          final normSelf = self.username.trim().toLowerCase();
          final fwd = packet.copyWith(
            hopCount: packet.hopCount + 1,
            visitedNodes: [...packet.visitedNodes, normSelf],
            pathTrace: [...packet.effectivePathTrace, normSelf],
          );
          if (_bleService.activeBleOnlyDeviceIds
                  .any((id) => id != bleOriginDeviceId) &&
              _bleService.hasOpenBleOnlyLink) {
            await _bleService.broadcastRawFrameToBleOnlyPeers(
              {'t': 'mesh_pkt', 'pkt': fwd.toJson()},
              excludeUsernames:
                  fwd.visitedNodes.map((e) => e.toLowerCase()).toSet(),
              excludeDeviceIds: exclBleDevices,
            );
          } else {
            await _enqueuePendingRelayPacket(
              fwd,
              targetPeerId: packet.receiverId,
            );
          }
        }
        _appendEvent('Relay queued/skipped: ${decision.reason}');
      } else {
        return;
      }
    }
    notifyListeners();
  }

  Future<void> _handleLocalDelivery(
    LocalAccount self,
    MeshPacket packet,
    String fromLinkId,
  ) async {
    final directSocketIp = _extractIpFromLinkId(fromLinkId);
    if (directSocketIp != null && _isValidIpv4(directSocketIp)) {
      _lockWifiPeer(
        packet.senderId,
        directSocketIp,
        port: packet.senderTcpPort > 0 ? packet.senderTcpPort : meshTcpPort,
        udpPort: packet.senderUdpPort > 0 ? packet.senderUdpPort : meshUdpPort,
      );
    }

    if (packet.type == MeshPacketType.voicePcm) {
      // Live voice strictly uses dedicated raw binary UDP port 45460 — ignore JSON/Base64 voice.
      return;
    }
    if (packet.type == MeshPacketType.videoFrame) {
      if (fromLinkId.startsWith('ble:')) {
        return;
      }
      final normSender = packet.senderId.trim().toLowerCase();
      if (!_savedFriendUsernames.contains(normSender)) return;
      try {
        final meta = _decodeMetadata(packet.metadataJson);
        final seq = (meta['seq'] as num?)?.toInt() ?? 0;
        final rawBytes = base64Decode(packet.encryptedPayload);
        voiceCallEngine.feedRelayedCallFrame(
          callId: packet.ackForPacketId,
          senderUsername: packet.senderId,
          isVideoFrame: true,
          seq: seq,
          payload: rawBytes,
        );
      } catch (_) {}
      return;
    }

    if (packet.type == MeshPacketType.filePause) {
      final tid = packet.ackForPacketId;
      if (tid.isNotEmpty) {
        _pausedTransferIds.add(tid);
        final inc = _incomingVideoTransfers[tid];
        if (inc != null) {
          inc.isPaused = true;
          inc.currentSpeedBytesPerSec = 0.0;
        }
        final cur = _transferDetails[tid];
        if (cur != null) {
          _transferDetails[tid] =
              cur.copyWith(isPaused: true, speedBytesPerSec: 0.0);
        }
        notifyListeners();
      }
      return;
    }

    if (packet.type == MeshPacketType.fileResume) {
      final tid = packet.ackForPacketId;
      if (tid.isNotEmpty) {
        _pausedTransferIds.remove(tid);
        final inc = _incomingVideoTransfers[tid];
        if (inc != null) {
          inc.isPaused = false;
        }
        final cur = _transferDetails[tid];
        if (cur != null) {
          _transferDetails[tid] = cur.copyWith(isPaused: false);
        }
        notifyListeners();
      }
      return;
    }

    if (packet.type == MeshPacketType.fileCancel) {
      final tid = packet.ackForPacketId;
      if (tid.isNotEmpty) {
        _cancelledTransferIds.add(tid);
        _pausedTransferIds.remove(tid);
        _transferProgress.remove(tid);
        final inc = _incomingVideoTransfers.remove(tid);
        if (inc != null) {
          inc.isCancelled = true;
          try {
            await File(inc.ckptPath).writeAsString(
              jsonEncode({
                'messageId': tid,
                'receivedChunks': inc.receivedChunks,
                'byteLength': inc.receivedBytes,
                'selectedSegments': inc.selectedSegments,
              }),
              flush: true,
            );
          } catch (_) {}
        }
        final cur = _transferDetails[tid];
        if (cur != null) {
          _transferDetails[tid] = cur.copyWith(
            isCancelled: true,
            isPaused: false,
            speedBytesPerSec: 0.0,
          );
        }
        notifyListeners();
      }
      return;
    }

    if (packet.type == MeshPacketType.typing) {
      final meta = _decodeMetadata(packet.metadataJson);
      final active = (meta['isTyping'] as bool?) ?? true;
      final groupId = packet.groupId;
      final key = groupId.isNotEmpty
          ? 'group:$groupId|${packet.senderId.trim().toLowerCase()}'
          : packet.senderId.trim().toLowerCase();
      if (active) {
        _typingExpiryMs[key] = DateTime.now().millisecondsSinceEpoch + 3100;
        _scheduleTypingExpiry(key, 3150);
      } else {
        _typingExpiryMs.remove(key);
        _typingExpiryTimers.remove(key)?.cancel();
      }
      return;
    }

    if (packet.type == MeshPacketType.routeReq) {
      await _handleIncomingRouteReq(self, packet, fromLinkId);
      return;
    }

    if (packet.type == MeshPacketType.routeRep) {
      await _handleIncomingRouteRep(self, packet);
      return;
    }

    if (packet.type == MeshPacketType.routeErr) {
      await _handleIncomingRouteErr(self, packet);
      return;
    }

    if (packet.type == MeshPacketType.pingCheck) {
      await _handleIncomingPingCheck(self, packet, fromLinkId);
      return;
    }

    if (packet.type == MeshPacketType.peerGpsSync) {
      await _handleIncomingPeerGpsSync(self, packet);
      return;
    }

    if (packet.type == MeshPacketType.sosAlert) {
      final meta = _decodeMetadata(packet.metadataJson);
      final rawTargets = meta['targetFriendIds'];
      final targetIds = rawTargets is List
          ? rawTargets
              .map((e) => e.toString().trim().toLowerCase())
              .where((e) => e.isNotEmpty)
              .toList()
          : const <String>[];
      _emitWakeupPulseForFlag(wakeFlagSos, durationMs: 6000);
      unawaited(_internetSosBridge.publishSosPacket(packet));
      await _handleIncomingSosAlert(
        self: self,
        alertId: (meta['alertId'] as String?) ?? packet.packetId,
        senderUsername: packet.senderId.trim().toLowerCase(),
        senderDisplayName: packet.senderName,
        senderPublicKeyBase64: packet.senderPublicKey,
        senderAvatarBase64: packet.senderAvatarBase64,
        lat: (meta['lat'] as num?)?.toDouble() ?? 0.0,
        lng: (meta['lng'] as num?)?.toDouble() ?? 0.0,
        accuracy: (meta['accuracy'] as num?)?.toDouble() ?? 0.0,
        altitude: (meta['altitude'] as num?)?.toDouble() ?? 0.0,
        batteryPercent: (meta['batteryPercent'] as num?)?.toInt() ?? 100,
        timestampMs: (meta['timestampMs'] as num?)?.toInt() ?? packet.timestamp,
        viaPath: packet.visitedNodes.join(' -> '),
        hopCount: packet.hopsTraversed,
        sosScope: SosScope.fromWire(meta['sosScope'] as String?),
        targetFriendIds: targetIds,
      );
      return;
    }

    if (packet.type == MeshPacketType.sosStop) {
      unawaited(_internetSosBridge.publishSosPacket(packet));
      _handleIncomingSosStop(packet.senderId.trim().toLowerCase());
      return;
    }

    if (packet.type == MeshPacketType.presence ||
        packet.type == MeshPacketType.presencePing) {
      await _handleIncomingPresence(self, packet, directSocketIp);
      return;
    }

    if (packet.type == MeshPacketType.groupCreate) {
      await _handleIncomingGroupCreate(self, packet);
      return;
    }

    if (packet.type == MeshPacketType.groupDelete) {
      await _handleIncomingGroupDelete(self, packet);
      return;
    }

    if (packet.type == MeshPacketType.groupMsg) {
      _clearTypingForSender(packet.senderId, groupId: packet.groupId);
      await _handleIncomingGroupMessage(self, packet);
      return;
    }

    if (packet.type == MeshPacketType.ack) {
      final ackId = packet.ackForPacketId;
      _pendingAckTimers.remove(ackId)?.cancel();
      _pendingAckTracks.remove(ackId);
      final senderNorm = packet.senderId.trim().toLowerCase();
      _completeRouteWaiters(senderNorm);

      if (ackId.startsWith('ping_')) {
        final hops = packet.hopsTraversed;
        final via = hops > 1
            ? (_formatFriendlyPathTrace(
                  packet.effectivePathTrace,
                  excludePeerId: senderNorm,
                ) ??
                (packet.visitedNodes.length > 1
                    ? packet.visitedNodes.last
                    : null))
            : null;
        await _upsertPeerReachability(
          username: senderNorm,
          displayName: packet.senderName.isNotEmpty ? packet.senderName : senderNorm,
          publicKey: packet.senderPublicKey,
          signingPublicKeyBase64: packet.senderSigningKey,
          avatarBase64: packet.senderAvatarBase64,
          reachability: hops > 1
              ? PeerReachability.meshRelay
              : PeerReachability.directWifi,
          hopCount: hops,
          viaPeerName: via,
          wifiIp: hops <= 1 ? directSocketIp : null,
          notifyUi: true,
        );
        return;
      }

      await db.updateMessageDelivery(
        messageId: ackId,
        status: DeliveryStatus.delivered,
        hopCount: packet.hopsTraversed,
        viaPath: packet.visitedNodes.join(' -> '),
      );
      final targetConv = packet.groupId.isNotEmpty
          ? 'group:${packet.groupId}'
          : packet.senderId;
      onMessagesUpdated?.call(targetConv);
      _appendEvent('Delivery ACK from @${packet.senderId}');
      return;
    }

    if (packet.type == MeshPacketType.msgRead) {
      final readAt = packet.timestamp > 0
          ? packet.timestamp
          : DateTime.now().millisecondsSinceEpoch;
      final convKey = packet.groupId.isNotEmpty
          ? 'group:${packet.groupId}'
          : packet.senderId;
      await db.markOutgoingMessagesRead(
        ownerUsername: self.username,
        peerUsername: convKey,
        readAtMs: readAt,
      );
      onMessagesUpdated?.call(convKey);
      return;
    }

    if (packet.type == MeshPacketType.msgReact) {
      final meta = _decodeMetadata(packet.metadataJson);
      final msgId = (meta['messageId'] as String?) ?? packet.ackForPacketId;
      final emoji = (meta['emoji'] as String?) ?? '';
      if (msgId.isNotEmpty) {
        final msg = await db.getMessageById(self.username, msgId);
        if (msg != null) {
          final updated = Map<String, String>.from(msg.reactions);
          final sender = packet.senderId.trim().toLowerCase();
          if (emoji.isEmpty || updated[sender] == emoji) {
            updated.remove(sender);
          } else {
            updated[sender] = emoji;
          }
          await db.updateMessage(msg.copyWith(reactions: updated));
          onMessagesUpdated?.call(msg.peerUsername);
        }
      }
      return;
    }

    if (packet.type == MeshPacketType.msgEdit) {
      final meta = _decodeMetadata(packet.metadataJson);
      final msgId = (meta['messageId'] as String?) ?? packet.ackForPacketId;
      final newContent = (meta['newContent'] as String?) ?? '';
      if (msgId.isNotEmpty && newContent.isNotEmpty) {
        final msg = await db.getMessageById(self.username, msgId);
        if (msg != null &&
            msg.senderId.toLowerCase() == packet.senderId.toLowerCase() &&
            !msg.isDeleted) {
          await db.updateMessage(
            msg.copyWith(content: newContent, isEdited: true),
          );
          onMessagesUpdated?.call(msg.peerUsername);
          onPeersUpdated?.call();
        }
      }
      return;
    }

    if (packet.type == MeshPacketType.msgPin) {
      final meta = _decodeMetadata(packet.metadataJson);
      final msgId = (meta['messageId'] as String?) ?? packet.ackForPacketId;
      final pinned = (meta['pinned'] as bool?) ?? true;
      if (msgId.isNotEmpty) {
        final msg = await db.getMessageById(self.username, msgId);
        if (msg != null) {
          await db.updateMessage(msg.copyWith(isPinned: pinned));
          onMessagesUpdated?.call(msg.peerUsername);
        }
      }
      return;
    }

    if (packet.type == MeshPacketType.pollVote) {
      final meta = _decodeMetadata(packet.metadataJson);
      final msgId = (meta['messageId'] as String?) ?? packet.ackForPacketId;
      final selected = (meta['selectedIndices'] as List<dynamic>?)
              ?.whereType<num>()
              .map((n) => n.toInt())
              .toList() ??
          const <int>[];
      if (msgId.isNotEmpty) {
        final msg = await db.getMessageById(self.username, msgId);
        if (msg != null && msg.kind == MessageKind.poll) {
          final pollData = Map<String, dynamic>.from(msg.metadataMap);
          final votesRaw = pollData['votes'];
          final votes = <String, List<int>>{};
          if (votesRaw is Map) {
            for (final e in votesRaw.entries) {
              if (e.value is List) {
                votes[e.key.toString()] = (e.value as List)
                    .whereType<num>()
                    .map((n) => n.toInt())
                    .toList();
              }
            }
          }
          votes[packet.senderId.trim().toLowerCase()] = selected;
          pollData['votes'] = votes;
          await db.updateMessage(
            msg.copyWith(metadataJson: jsonEncode(pollData)),
          );
          onMessagesUpdated?.call(msg.peerUsername);
        }
      }
      return;
    }

    if (packet.type == MeshPacketType.storyPost) {
      await _handleIncomingStoryPost(self, packet);
      return;
    }

    if (packet.type == MeshPacketType.storyView) {
      final storyId = packet.ackForPacketId;
      if (storyId.isNotEmpty) {
        await db.addStoryViewer(
          ownerUsername: self.username,
          storyId: storyId,
          viewerUsername: packet.senderId,
        );
        onStoriesUpdated?.call();
      }
      return;
    }

    if (packet.type == MeshPacketType.deleteMsg) {
      final msgId = packet.ackForPacketId;
      if (msgId.isNotEmpty) {
        final existing = await db.getMessageById(self.username, msgId);
        if (existing != null) {
          await db.updateMessage(
            existing.copyWith(
              content: '🚫 This message was deleted',
              isDeleted: true,
              isPinned: false,
              clearMediaLocalPath: true,
            ),
          );
          onMessagesUpdated?.call(existing.peerUsername);
        } else {
          await db.deleteMessage(
            ownerUsername: self.username,
            peerUsername: packet.senderId,
            messageId: msgId,
          );
          onMessagesUpdated?.call(packet.senderId);
        }
        onPeersUpdated?.call();
        _appendEvent('Deleted message requested by @${packet.senderId}');
      }
      return;
    }

    if (packet.type == MeshPacketType.videoStart ||
        packet.type == MeshPacketType.fileStart) {
      await _handleIncomingVideoStart(self, packet, directSocketIp);
      return;
    }

    if (packet.type == MeshPacketType.videoChunk ||
        packet.type == MeshPacketType.fileChunk) {
      await _handleIncomingVideoChunk(self, packet, directSocketIp);
      return;
    }

    if (packet.type == MeshPacketType.text ||
        packet.type == MeshPacketType.image ||
        packet.type == MeshPacketType.voiceNote ||
        packet.type == MeshPacketType.pollCreate) {
      _clearTypingForSender(packet.senderId, groupId: packet.groupId);
      _removedFriendIds.remove(packet.senderId);
      var msgKind = MessageKind.text;
      if (packet.type == MeshPacketType.image) {
        msgKind = MessageKind.image;
      } else if (packet.type == MeshPacketType.voiceNote) {
        msgKind = MessageKind.audio;
      } else if (packet.type == MeshPacketType.pollCreate) {
        msgKind = MessageKind.poll;
      } else if (packet.messageKind == MessageKind.location.name) {
        msgKind = MessageKind.location;
      }

      String body = '[Encrypted message could not be verified]';
      String? mediaPath;
      int fileSize = packet.fileSizeBytes;
      if (packet.type == MeshPacketType.pollCreate &&
          packet.encryptedPayload.isEmpty) {
        final meta = _decodeMetadata(packet.metadataJson);
        body = (meta['question'] as String?) ?? 'Poll';
      } else {
        try {
          final clear = packet.iv == 'plain'
              ? utf8.decode(base64Decode(packet.encryptedPayload))
              : await CryptoService.decryptFromPeer(
                  cipherTextBase64: packet.encryptedPayload,
                  ivBase64: packet.iv,
                  receiverPrivateKeyJson: self.privateKeyJson,
                  senderPublicKeyBase64: packet.senderPublicKey,
                );
          if (msgKind == MessageKind.image) {
            final bytes = base64Decode(clear);
            mediaPath = await ImageCompressionService.saveIncomingBytes(
              messageId: packet.packetId,
              bytes: bytes,
            );
            fileSize = bytes.length;
            body = 'Photo';
          } else if (msgKind == MessageKind.audio) {
            final bytes = base64Decode(clear);
            mediaPath = await ImageCompressionService.voiceNotePath(
              messageId: packet.packetId,
            );
            await File(mediaPath).writeAsBytes(bytes, flush: true);
            fileSize = bytes.length;
            body = 'Voice message';
          } else {
            body = clear;
          }
        } catch (_) {}
      }

      final convKey = packet.groupId.isNotEmpty
          ? 'group:${packet.groupId}'
          : packet.senderId;

      final msg = ChatMessage(
        id: packet.packetId,
        ownerUsername: self.username,
        peerUsername: convKey,
        senderId: packet.senderId,
        receiverId: packet.groupId.isNotEmpty ? packet.groupId : self.username,
        content: body,
        kind: msgKind,
        mediaLocalPath: mediaPath,
        timestamp: packet.timestamp,
        isOutgoing: false,
        status: DeliveryStatus.delivered,
        hopCount: packet.hopsTraversed,
        viaPath: packet.visitedNodes.join(' -> '),
        fileSizeBytes: fileSize,
        replyToId: packet.replyToId,
        replyToSender: packet.replyToSender,
        replyToPreview: packet.replyToPreview,
        metadataJson: packet.metadataJson,
      );
      await db.insertMessage(msg);

      final existingPeer = await db.getPeer(self.username, packet.senderId);
      final unread = _activeChatPeerId == convKey
          ? 0
          : (existingPeer?.unreadCount ?? 0) + 1;

      final resolvedWifi = packet.hopsTraversed <= 1
          ? (directSocketIp ??
              packet.senderIp ??
              _resolveLockedWifiIp(packet.senderId) ??
              existingPeer?.effectiveWifiIp)
          : existingPeer?.effectiveWifiIp;
      await db.upsertPeer(
        PeerContact(
          ownerUsername: self.username,
          username: packet.senderId,
          displayName: packet.senderName,
          publicKeyBase64: packet.senderPublicKey,
          signingPublicKeyBase64: packet.senderSigningKey.isNotEmpty
              ? packet.senderSigningKey
              : (existingPeer?.signingPublicKeyBase64 ?? ''),
          avatarBase64: packet.senderAvatarBase64.isNotEmpty
              ? packet.senderAvatarBase64
              : (existingPeer?.avatarBase64 ?? ''),
          isFriend: existingPeer?.isFriend ?? false,
          isBlocked: existingPeer?.isBlocked ?? false,
          reachability: packet.hopsTraversed > 1
              ? PeerReachability.meshRelay
              : PeerReachability.directWifi,
          hopCount: packet.hopsTraversed,
          viaPeerName: packet.visitedNodes.length > 1
              ? packet.visitedNodes[packet.visitedNodes.length - 1]
              : null,
          wifiIp: resolvedWifi,
          bleDeviceId: existingPeer?.effectiveBleDeviceId,
          lastIpAddress: resolvedWifi,
          deviceAddress: existingPeer?.deviceAddress,
          tcpPort: packet.senderTcpPort > 0
              ? packet.senderTcpPort
              : (existingPeer?.tcpPort ?? meshTcpPort),
          udpPort: packet.senderUdpPort > 0
              ? packet.senderUdpPort
              : (existingPeer?.udpPort ?? meshUdpPort),
          lastMessagePreview: _previewForKind(msgKind, body),
          lastSeenMs: packet.timestamp,
          unreadCount: unread,
          isMuted: existingPeer?.isMuted ?? false,
        ),
      );

      _sendAck(self, packet, fromLinkId);
      if (msgKind == MessageKind.location) {
        final loc = OfflineLocationHelper.parseMetadata(
          packet.metadataJson,
          fallbackText: body,
        );
        if (loc != null) {
          unawaited(
            _recordPeerGpsPin(
              self: self,
              senderUsername: packet.senderId.trim().toLowerCase(),
              senderDisplayName: packet.senderName,
              senderAvatarBase64: packet.senderAvatarBase64,
              lat: loc.lat,
              lng: loc.lng,
              accuracy: loc.accuracy,
              altitude: 0.0,
              timestampMs: packet.timestamp,
              hopCount: packet.hopsTraversed,
              viaPeerName: packet.visitedNodes.length > 1
                  ? packet.visitedNodes[packet.visitedNodes.length - 1]
                  : null,
            ),
          );
        }
      }
      onMessagesUpdated?.call(convKey);
      onPeersUpdated?.call();
      if (existingPeer?.isMuted != true) {
        onIncomingMessageNotification?.call(
          IncomingNotificationEvent(
            conversationKey: convKey,
            senderUsername: packet.senderId,
            senderDisplayName: packet.senderName.isNotEmpty
                ? packet.senderName
                : packet.senderId,
            isGroup: false,
            title: packet.senderName.isNotEmpty
                ? packet.senderName
                : '@${packet.senderId}',
            body: _previewForKind(msgKind, body),
            kind: msgKind,
          ),
        );
      }
    } else if (packet.type == MeshPacketType.callOffer ||
        packet.type == MeshPacketType.videoCallOffer) {
      if (packet.timestamp > 0 &&
          (DateTime.now().millisecondsSinceEpoch - packet.timestamp) >
              callInviteMaxAgeMs) {
        _appendEvent('Dropped expired CALL_INVITE from @${packet.senderId}');
        return;
      }
      final isVideo = packet.type == MeshPacketType.videoCallOffer;
      final isBleOrigin = fromLinkId.startsWith('ble:');
      final existing = await db.getPeer(self.username, packet.senderId);
      final normSender = packet.senderId.trim().toLowerCase();
      final isSenderFriend =
          existing?.isFriend == true || _savedFriendUsernames.contains(normSender);
      final friendSet = <String>{
        ..._savedFriendUsernames,
        if (isSenderFriend) normSender,
      };
      final trustedChain = isSenderFriend &&
          ((isBleOrigin && packet.hopsTraversed <= 1) ||
              MeshRouter.areAllHopsSavedFriends(
                packet,
                localUsername: self.username,
                savedFriendUsernames: friendSet,
              ));
      if (!trustedChain) {
        _appendEvent(
          'Blocked ${isVideo ? "VIDEO" : "VOICE"} CALL_INVITE from non-friend or untrusted relay @${packet.senderId}',
        );
        return;
      }

      final candidateIp = [
        directSocketIp,
        _resolveLockedWifiIp(packet.senderId),
        packet.senderIp,
      ].firstWhere(
        (ip) => ip != null && _isValidIpv4(ip),
        orElse: () => null,
      );
      final hasDirectIp = candidateIp != null && _isValidIpv4(candidateIp);
      final isMultiHop = !isBleOrigin && packet.hopsTraversed > 1 && !hasDirectIp;
      final isBleFallback = !hasDirectIp && !isMultiHop;
      if (packet.packetId.isNotEmpty) {
        final prev = _incomingCallReplyRoutes[packet.packetId];
        _incomingCallReplyRoutes[packet.packetId] = (
          tcpLinkId: fromLinkId.isNotEmpty && !isBleOrigin
              ? fromLinkId
              : prev?.tcpLinkId,
          udpIp: hasDirectIp ? candidateIp : prev?.udpIp,
          udpPort: packet.senderUdpPort > 0
              ? packet.senderUdpPort
              : (prev?.udpPort ?? meshUdpPort),
        );
      }
      final avatar = packet.senderAvatarBase64.isNotEmpty
          ? packet.senderAvatarBase64
          : (existing?.avatarBase64 ?? '');
      _appendEvent(
        isMultiHop
            ? 'Incoming ${isVideo ? "VIDEO" : "VOICE"} CALL_INVITE via Mesh Relay (${packet.hopsTraversed} hops) from @${packet.senderId}'
            : hasDirectIp
                ? 'Incoming ${isVideo ? "VIDEO" : "VOICE"} CALL_INVITE via ${isBleOrigin ? "BLE+Wi-Fi" : "TCP"} from @${packet.senderId} ($candidateIp)'
                : 'Incoming ${isVideo ? "VIDEO" : "VOICE"} CALL_INVITE via BLE from @${packet.senderId}',
      );
      voiceCallEngine.setIncomingRinging(
        callId: packet.packetId,
        peerUsername: packet.senderId,
        peerDisplayName: packet.senderName,
        peerAvatarBase64: avatar,
        peerIp: hasDirectIp ? candidateIp : null,
        peerUdpPort: packet.voiceUdpPort > 0
            ? packet.voiceUdpPort
            : VoiceCallEngine.defaultVoiceUdpPort,
        isVideoCall: isVideo,
        isMultiHopRelay: isMultiHop,
        hopCount: packet.hopsTraversed,
        isBleFallback: isBleFallback,
      );
    } else if (packet.type == MeshPacketType.callAccept ||
        packet.type == MeshPacketType.videoCallAccept) {
      final isBleOrigin = fromLinkId.startsWith('ble:');
      final existing = await db.getPeer(self.username, packet.senderId);
      final normSender = packet.senderId.trim().toLowerCase();
      final isSenderFriend =
          existing?.isFriend == true || _savedFriendUsernames.contains(normSender);
      final friendSet = <String>{
        ..._savedFriendUsernames,
        if (isSenderFriend) normSender,
      };
      if (!isSenderFriend ||
          (!(isBleOrigin && packet.hopsTraversed <= 1) &&
              !MeshRouter.areAllHopsSavedFriends(
                packet,
                localUsername: self.username,
                savedFriendUsernames: friendSet,
              ))) {
        return;
      }
      final isVideo = packet.type == MeshPacketType.videoCallAccept;
      final candidateIp = [
        directSocketIp,
        _resolveLockedWifiIp(packet.senderId),
        packet.senderIp,
      ].firstWhere(
        (ip) => ip != null && _isValidIpv4(ip),
        orElse: () => null,
      );
      final hasDirectIp = candidateIp != null && _isValidIpv4(candidateIp);
      final isMultiHop = !isBleOrigin && packet.hopsTraversed > 1 && !hasDirectIp;
      final isBleFallback = !hasDirectIp && !isMultiHop;
      _appendEvent(
        isMultiHop
            ? 'CALL_ACCEPT received via Mesh Relay (${packet.hopsTraversed} hops) from @${packet.senderId}'
            : hasDirectIp
                ? 'CALL_ACCEPT received via ${isBleOrigin ? "BLE+Wi-Fi" : "TCP"} from @${packet.senderId} ($candidateIp)'
                : 'CALL_ACCEPT received via BLE from @${packet.senderId}',
      );
      await voiceCallEngine.startActiveCall(
        remoteIp: hasDirectIp ? candidateIp : null,
        remotePort: packet.voiceUdpPort > 0
            ? packet.voiceUdpPort
            : VoiceCallEngine.defaultVoiceUdpPort,
        isVideoCall: isVideo ? true : null,
        isMultiHopRelay: isMultiHop,
        hopCount: packet.hopsTraversed,
        isBleFallback: isBleFallback,
      );
    } else if (packet.type == MeshPacketType.callDecline ||
        packet.type == MeshPacketType.callEnd ||
        packet.type == MeshPacketType.videoCallDecline ||
        packet.type == MeshPacketType.videoCallEnd) {
      if (packet.ackForPacketId.isNotEmpty) {
        _incomingCallReplyRoutes.remove(packet.ackForPacketId);
      } else {
        _incomingCallReplyRoutes.clear();
      }
      unawaited(
        PlatformBridge.cancelIncomingCallNotification(
          peerUsername: packet.senderId,
          callId: packet.ackForPacketId.isNotEmpty ? packet.ackForPacketId : null,
        ),
      );
      await voiceCallEngine.endCall('Call ended by @${packet.senderId}');
    }
  }

  Map<String, dynamic> _decodeMetadata(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) return const {};
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {}
    return const {};
  }

  String _previewForKind(MessageKind kind, String fallback) {
    return switch (kind) {
      MessageKind.image => '📷 Photo',
      MessageKind.video => '🎥 Video',
      MessageKind.audio => '🎤 Voice message',
      MessageKind.file => '📎 $fallback',
      MessageKind.location => '📍 Location',
      MessageKind.poll => '📊 Poll: $fallback',
      MessageKind.text => fallback,
    };
  }

  Future<void> _handleIncomingStoryPost(
    LocalAccount self,
    MeshPacket packet,
  ) async {
    final sender = packet.senderId.trim().toLowerCase();
    if (sender.isEmpty || sender == self.username.toLowerCase()) return;
    final meta = _decodeMetadata(packet.metadataJson);
    final kind = (meta['kind'] as String?) ?? 'text';
    final content = (meta['content'] as String?) ?? '';
    final bgColor = (meta['bgColorValue'] as num?)?.toInt() ?? 0xFF0B6E5C;
    final createdAt = (meta['createdAtMs'] as num?)?.toInt() ?? packet.timestamp;
    final expiresAt = (meta['expiresAtMs'] as num?)?.toInt() ??
        (createdAt + const Duration(hours: 24).inMilliseconds);
    if (DateTime.now().millisecondsSinceEpoch > expiresAt) return;

    String? mediaPath;
    if (kind == 'image' && packet.encryptedPayload.isNotEmpty) {
      try {
        final bytes = base64Decode(packet.encryptedPayload);
        mediaPath = await ImageCompressionService.saveIncomingBytes(
          messageId: 'story_${packet.packetId}',
          bytes: bytes,
        );
      } catch (_) {}
    }

    await db.upsertStory(
      MeshStory(
        id: packet.packetId,
        ownerUsername: self.username,
        authorUsername: sender,
        authorDisplayName: packet.senderName.isNotEmpty ? packet.senderName : sender,
        authorAvatarBase64: packet.senderAvatarBase64,
        kind: kind,
        content: content,
        bgColorValue: bgColor,
        mediaLocalPath: mediaPath,
        createdAtMs: createdAt,
        expiresAtMs: expiresAt,
      ),
    );
    _appendEvent('New 24h status update from @$sender');
    onStoriesUpdated?.call();
    notifyListeners();
  }

  void _completeRouteWaiters(String peerId, [bool found = true]) {
    final norm = peerId.trim().toLowerCase();
    if (norm.isEmpty) return;
    _probeOfflineTimers.remove(norm)?.cancel();
    final waiters = _pendingRouteDiscoveries.remove(norm);
    if (waiters != null) {
      for (final c in waiters) {
        if (!c.isCompleted) c.complete(found);
      }
    }
  }

  Future<bool> discoverRouteToPeer(
    String targetPeerId, {
    Duration timeout = const Duration(seconds: 4),
    bool force = false,
  }) async {
    final self = _account;
    final norm = targetPeerId.trim().toLowerCase();
    if (self == null || norm.isEmpty || norm == self.username.toLowerCase()) {
      return false;
    }

    final hasNeighbors =
        _activeSockets.isNotEmpty || _bleService.hasOpenBleOnlyLink;
    if (!hasNeighbors) {
      return _router.getRoute(norm) != null;
    }

    final completer = Completer<bool>();
    _pendingRouteDiscoveries
        .putIfAbsent(norm, () => <Completer<bool>>[])
        .add(completer);

    if (_router.shouldBroadcastRouteReq(norm, force: force)) {
      final req = await _signPacket(
        self,
        _router.buildRouteReqPacket(
          localUsername: self.username,
          localDisplayName: self.displayName,
          localPublicKey: self.publicKeyBase64,
          localAvatarBase64: self.avatarBase64,
          targetPeerId: norm,
          localIp: _localIp,
          hopLimit: _effectiveOutgoingMaxHops,
        ),
      );
      final bytes = req.toJsonBytes();
      for (final linkId in _activeSockets.keys.toList()) {
        _sendFrame(linkId, bytes);
      }
      if (_bleService.hasOpenBleOnlyLink) {
        unawaited(
          _bleService.broadcastRawFrameToBleOnlyPeers({
            't': 'mesh_pkt',
            'pkt': req.toJson(),
          }),
        );
      }
      _appendEvent(
        'ROUTE_REQ broadcast for @$norm (${_settings.isUnlimitedHops ? "Unlimited hops" : "max ${_settings.hopLimit} hops"})',
      );
    }

    try {
      return await completer.future.timeout(timeout, onTimeout: () {
        _pendingRouteDiscoveries[norm]?.remove(completer);
        return _router.getRoute(norm) != null;
      });
    } catch (_) {
      return false;
    }
  }

  Future<bool> probePeerReachability(
    String targetPeerId, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final self = _account;
    final norm = targetPeerId.trim().toLowerCase();
    if (self == null || norm.isEmpty || norm == self.username.toLowerCase()) {
      return false;
    }

    // Cancel any older offline timer for this peer
    _probeOfflineTimers.remove(norm)?.cancel();

    // Send targeted PING_CHECK if a route already exists
    final existingLinks = _router
        .resolveOutboundLinks(targetPeerId: norm)
        .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
        .toList();
    if (existingLinks.isNotEmpty) {
      final ping = await _signPacket(
        self,
        MeshPacket(
          packetId: 'ping_${const Uuid().v4()}',
          type: MeshPacketType.pingCheck,
          senderId: self.username,
          senderName: self.displayName,
          senderPublicKey: self.publicKeyBase64,
          senderAvatarBase64: self.avatarBase64,
          receiverId: norm,
          hopCount: 0,
          maxHops: _effectiveOutgoingMaxHops,
          visitedNodes: [self.username],
          pathTrace: [self.username],
          senderIp: _localIp,
        ),
      );
      _router.markPacketSeenLocally(ping.packetId);
      final bytes = ping.toJsonBytes();
      for (final l in existingLinks) {
        _sendFrame(l, bytes);
      }
    }

    // Also broadcast a fresh ROUTE_REQ if route is missing, multi-hop, or stale (>5s)
    final staleOrMultiHop =
        _router.isRouteStaleOrMissing(norm, maxAgeMs: 5000) ||
            (_router.getRoute(norm)?.hopCount ?? 0) > 1;
    final found = await discoverRouteToPeer(
      norm,
      timeout: timeout,
      force: staleOrMultiHop,
    );

    if (!found) {
      final lastSeen = _peerLastSeen[norm];
      final freshHeartbeat = lastSeen != null &&
          DateTime.now().difference(lastSeen).inSeconds <= 4;
      if (!freshHeartbeat) {
        await _markPeerOffline(
          norm,
          reason: 'Multi-hop reachability probe timed out (4s)',
        );
        return false;
      }
    }
    return true;
  }

  Future<void> _handleIncomingRouteReq(
    LocalAccount self,
    MeshPacket packet,
    String fromLinkId,
  ) async {
    final meta = _decodeMetadata(packet.metadataJson);
    final normSelf = self.username.toLowerCase();
    final targetId =
        ((meta['targetId'] as String?) ?? packet.receiverId).trim().toLowerCase();
    final originId =
        ((meta['originId'] as String?) ?? packet.senderId).trim().toLowerCase();
    if (originId.isEmpty || originId == normSelf) return;

    final reverseQueue = packet.visitedNodes
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toList();

    List<String> forwardTrace;
    String repTargetName = self.displayName;
    String repTargetPubKey = self.publicKeyBase64;
    String repTargetAvatar = self.avatarBase64;
    String? repTargetIp = _localIp;
    int repMinRssi = (meta['minRssiDbm'] as num?)?.toInt() ?? -50;
    bool repAllWifi =
        (meta['allWifi'] as bool? ?? true) && !fromLinkId.startsWith('ble:');

    if (targetId == normSelf) {
      forwardTrace = [
        ...packet.effectivePathTrace,
        normSelf,
      ];
    } else {
      final cached = _router.getRoute(targetId);
      if (cached == null) return;
      forwardTrace = [
        ...packet.effectivePathTrace,
        if (cached.pathTrace.isNotEmpty) ...cached.pathTrace else cached.peerId,
      ];
      repTargetName = cached.displayName;
      repTargetPubKey = cached.publicKeyBase64;
      repTargetAvatar = cached.avatarBase64;
      repTargetIp = cached.ipAddress;
      if (cached.rssiDbm < repMinRssi) repMinRssi = cached.rssiDbm;
      repAllWifi = repAllWifi && cached.isWifiTransport;
    }

    final nextReverse =
        reverseQueue.isNotEmpty ? reverseQueue.last : originId;
    final reply = await _signPacket(
      self,
      MeshPacket(
        type: MeshPacketType.routeRep,
        senderId: targetId == normSelf ? self.username : targetId,
        senderName: repTargetName,
        senderPublicKey: repTargetPubKey,
        senderAvatarBase64: repTargetAvatar,
        receiverId: originId,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [normSelf],
        pathTrace: [normSelf],
        senderIp: repTargetIp,
        metadataJson: jsonEncode({
          'originId': originId,
          'targetId': targetId,
          'targetName': repTargetName,
          'targetPublicKey': repTargetPubKey,
          'targetAvatarBase64': repTargetAvatar,
          'targetIp': repTargetIp,
          'forwardTrace': forwardTrace,
          'reverseQueue': reverseQueue,
          'minRssiDbm': repMinRssi,
          'allWifi': repAllWifi,
        }),
      ),
    );
    _router.markPacketSeenLocally(reply.packetId);
    final bytes = reply.toJsonBytes();
    var sent = false;
    if (fromLinkId.startsWith('ble:')) {
      final devId = fromLinkId.substring(4);
      if (devId.isNotEmpty) {
        sent = await _bleService.sendJsonFrame(
          devId,
          {'t': 'mesh_pkt', 'pkt': reply.toJson()},
          allowConnect: true,
        );
      }
    } else if (fromLinkId.isNotEmpty && _sendFrame(fromLinkId, bytes)) {
      sent = true;
    }
    if (!sent) {
      for (final l in _router.resolveOutboundLinks(targetPeerId: nextReverse)) {
        if (_sendFrame(l, bytes)) sent = true;
      }
    }
    if (!sent && _bleService.hasOpenBleOnlyLink) {
      unawaited(
        _bleService.broadcastRawFrameToBleOnlyPeers({
          't': 'mesh_pkt',
          'pkt': reply.toJson(),
        }),
      );
    }
  }

  Future<void> _handleIncomingRouteRep(
    LocalAccount self,
    MeshPacket packet,
  ) async {
    final meta = _decodeMetadata(packet.metadataJson);
    final targetId =
        ((meta['targetId'] as String?) ?? packet.senderId).trim().toLowerCase();
    if (targetId.isEmpty || targetId == self.username.toLowerCase()) return;

    final route = _router.getRoute(targetId);
    final hops = route?.hopCount ?? packet.hopsTraversed;
    final viaSummary = (route != null
            ? _formatFriendlyPathTrace(route.pathTrace, excludePeerId: targetId)
            : null) ??
        route?.formatPathSummary(localUsername: self.username) ??
        (packet.visitedNodes.length > 1 ? packet.visitedNodes.last : null);
    _recordPeerHeartbeat(targetId);
    await _upsertPeerReachability(
      username: targetId,
      displayName: route?.displayName ??
          (packet.senderName.isNotEmpty ? packet.senderName : targetId),
      publicKey: route?.publicKeyBase64 ?? packet.senderPublicKey,
      avatarBase64: route?.avatarBase64 ?? packet.senderAvatarBase64,
      reachability:
          hops > 1 ? PeerReachability.meshRelay : PeerReachability.directWifi,
      hopCount: hops,
      viaPeerName: hops > 1 ? viaSummary : null,
      wifiIp: route?.ipAddress,
      notifyUi: true,
    );
    _completeRouteWaiters(targetId);
    _appendEvent(
      'ROUTE_REP locked shortest path: @$targetId in $hops hop${hops == 1 ? '' : 's'}${viaSummary != null ? ' via $viaSummary' : ''}',
    );
    await _flushPendingOutbox();
    await _flushPendingRelayQueue();
    notifyListeners();
  }

  Future<void> _handleIncomingRouteErr(
    LocalAccount self,
    MeshPacket packet,
  ) async {
    final meta = _decodeMetadata(packet.metadataJson);
    final brokenTarget =
        (meta['targetId'] as String? ?? '').trim().toLowerCase();
    final brokenNextHop =
        (meta['brokenNextHop'] as String? ?? '').trim().toLowerCase();
    if (brokenTarget.isEmpty) return;

    final res = _router.invalidateRoute(
      destinationPeerId: brokenTarget,
      brokenNextHopPeerId: brokenNextHop.isNotEmpty ? brokenNextHop : null,
    );
    _appendEvent(
      res.promotedBackup != null
          ? 'ROUTE_ERR: switched @$brokenTarget to backup route (${res.promotedBackup!.hopCount} hops)'
          : 'ROUTE_ERR: route to @$brokenTarget lost — rediscovering...',
    );
    if (res.promotedBackup != null) {
      await _syncRoutesToDb(_router.allRoutes);
      await _flushPendingOutbox();
      await _flushPendingRelayQueue();
    } else {
      final recovered = await discoverRouteToPeer(
        brokenTarget,
        timeout: const Duration(seconds: 4),
        force: true,
      );
      if (!recovered) {
        await _markPeerOffline(
          brokenTarget,
          reason: 'ROUTE_ERR confirmed path unavailable',
        );
      }
    }
  }

  Future<void> _handleIncomingPingCheck(
    LocalAccount self,
    MeshPacket packet,
    String fromLinkId,
  ) async {
    final senderNorm = packet.senderId.trim().toLowerCase();
    if (senderNorm.isEmpty || senderNorm == self.username.toLowerCase()) return;
    _sendAck(self, packet, fromLinkId);
  }

  Future<void> _sendRouteErrUpstream(
    LocalAccount self, {
    required String fromLinkId,
    required String targetPeerId,
    required String originPeerId,
    String? brokenNextHop,
  }) async {
    final normOrigin = originPeerId.trim().toLowerCase();
    if (normOrigin.isEmpty || normOrigin == self.username.toLowerCase()) return;
    final errPkt = await _signPacket(
      self,
      MeshPacket(
        type: MeshPacketType.routeErr,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        receiverId: normOrigin,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        metadataJson: jsonEncode({
          'targetId': targetPeerId.trim().toLowerCase(),
          if (brokenNextHop != null) 'brokenNextHop': brokenNextHop,
          'reportedBy': self.username,
        }),
      ),
    );
    _router.markPacketSeenLocally(errPkt.packetId);
    final bytes = errPkt.toJsonBytes();
    if (fromLinkId.startsWith('ble:')) {
      final devId = fromLinkId.substring(4);
      if (devId.isNotEmpty) {
        await _bleService.sendJsonFrame(
          devId,
          {'t': 'mesh_pkt', 'pkt': errPkt.toJson()},
          allowConnect: true,
        );
        return;
      }
    } else if (fromLinkId.isNotEmpty && _sendFrame(fromLinkId, bytes)) {
      return;
    }
    for (final l in _router.resolveOutboundLinks(targetPeerId: normOrigin)) {
      _sendFrame(l, bytes);
    }
  }

  void _scheduleMultiHopAckWatch(
    MeshPacket packet,
    String nextHopLinkId, {
    int attempts = 0,
  }) {
    if (packet.packetId.isEmpty ||
        packet.type == MeshPacketType.ack ||
        packet.type == MeshPacketType.typing ||
        packet.type == MeshPacketType.voicePcm ||
        packet.type == MeshPacketType.videoFrame) {
      return;
    }
    final target = packet.receiverId.trim().toLowerCase();
    if (target.isEmpty || target == MeshPacket.broadcastTarget) return;
    final route = _router.getRoute(target);
    final track = _PendingAckTrack(
      packetId: packet.packetId,
      targetPeerId: target,
      nextHopLinkId: nextHopLinkId,
      nextHopPeerId: route?.effectiveNextHopPeerId ?? target,
      packet: packet,
      attempts: attempts,
    );
    _pendingAckTracks[packet.packetId] = track;
    _pendingAckTimers.remove(packet.packetId)?.cancel();
    _pendingAckTimers[packet.packetId] = Timer(
      const Duration(seconds: 1),
      () => unawaited(_handleAckTimeoutOrBrokenLink(track)),
    );
  }

  Future<void> _handleAckTimeoutOrBrokenLink(_PendingAckTrack track) async {
    _pendingAckTimers.remove(track.packetId);
    final active = _pendingAckTracks.remove(track.packetId);
    if (active == null || !_isRunning || _account == null) return;

    const maxAckRetries = 10;
    if (track.attempts < maxAckRetries) {
      var liveLinks = _router
          .resolveOutboundLinks(targetPeerId: track.targetPeerId)
          .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
          .toList();

      final lockedIp = _resolveLockedWifiIp(track.targetPeerId);
      if (liveLinks.isEmpty && lockedIp != null && _isValidIpv4(lockedIp)) {
        await _connectTcpAndWaitRoute(lockedIp, track.targetPeerId);
        liveLinks = _router
            .resolveOutboundLinks(targetPeerId: track.targetPeerId)
            .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
            .toList();
      }

      if (liveLinks.isNotEmpty) {
        final bytes = track.packet.toJsonBytes();
        var resent = false;
        for (final link in liveLinks) {
          if (_sendFrame(link, bytes)) resent = true;
        }
        if (resent) {
          _scheduleMultiHopAckWatch(
            track.packet,
            liveLinks.first,
            attempts: track.attempts + 1,
          );
          return;
        }
      }

      // Multi-hop self-healing reroute after 2 quick 1s retries
      final route = _router.getRoute(track.targetPeerId);
      if (route != null && !route.isDirect && track.attempts >= 2) {
        final invalidation = _router.invalidateRoute(
          destinationPeerId: track.targetPeerId,
          brokenNextHopPeerId: track.nextHopPeerId,
          brokenLinkId: track.nextHopLinkId,
        );
        if (invalidation.promotedBackup != null) {
          final backupLink = invalidation.promotedBackup!.nextHopLinkId;
          if (_sendFrame(backupLink, track.packet.toJsonBytes())) {
            _scheduleMultiHopAckWatch(
              track.packet,
              backupLink,
              attempts: track.attempts + 1,
            );
            return;
          }
        }
        final discovered = await discoverRouteToPeer(
          track.targetPeerId,
          timeout: const Duration(seconds: 2),
          force: true,
        );
        if (discovered) {
          final newLinks = _router
              .resolveOutboundLinks(targetPeerId: track.targetPeerId)
              .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
              .toList();
          if (newLinks.isNotEmpty &&
              _sendFrame(newLinks.first, track.packet.toJsonBytes())) {
            _scheduleMultiHopAckWatch(
              track.packet,
              newLinks.first,
              attempts: track.attempts + 1,
            );
            return;
          }
        }
      }

      // If peer still has a locked Wi-Fi IP or active heartbeat, keep retrying every 1s
      if (lockedIp != null && _isValidIpv4(lockedIp)) {
        unawaited(_sendUdpBeaconToHost(lockedIp));
        _scheduleMultiHopAckWatch(
          track.packet,
          track.nextHopLinkId,
          attempts: track.attempts + 1,
        );
        return;
      }
    }

    _peersWithPendingOutbox.add(track.targetPeerId);
    await _enqueuePendingRelayPacket(
      track.packet,
      targetPeerId: track.targetPeerId,
    );
  }

  Future<void> _handleIncomingPresence(
    LocalAccount self,
    MeshPacket packet,
    String? directSocketIp,
  ) async {
    final sender = packet.senderId.trim().toLowerCase();
    if (sender.isEmpty || sender == self.username) return;
    if (packet.senderDeviceId.isNotEmpty) {
      _peerElectionIds[sender] = packet.senderDeviceId;
    }

    final meta = _decodeMetadata(packet.metadataJson);
    final metaIp = (meta['myIp'] as String?)?.trim();
    final metaTcpPort = ((meta['tcpPort'] as num?)?.toInt() ?? 0) > 0
        ? (meta['tcpPort'] as num).toInt()
        : (packet.senderTcpPort > 0 ? packet.senderTcpPort : meshTcpPort);
    final metaUdpPort = ((meta['udpPort'] as num?)?.toInt() ?? 0) > 0
        ? (meta['udpPort'] as num).toInt()
        : (packet.senderUdpPort > 0 ? packet.senderUdpPort : meshUdpPort);

    final hops = packet.hopsTraversed;
    final viaName = _formatFriendlyPathTrace(
          packet.effectivePathTrace,
          excludePeerId: sender,
        ) ??
        (packet.visitedNodes.length > 1 ? packet.visitedNodes.last : null);
    final directIp = hops <= 1
        ? [directSocketIp, packet.senderIp, metaIp].firstWhere(
            (ip) => ip != null && _isValidIpv4(ip),
            orElse: () => null,
          )
        : null;
    _recordPeerHeartbeat(
      sender,
      wifiIp: directIp,
      tcpPort: metaTcpPort,
      udpPort: metaUdpPort,
    );
    _completeRouteWaiters(sender);
    _mergeDiscoveredPeer(
      username: sender,
      displayName: packet.senderName.isNotEmpty ? packet.senderName : sender,
      wifiAddress: directIp,
      publicKeyBase64: packet.senderPublicKey,
      avatarBase64: packet.senderAvatarBase64,
      transportTag: directIp != null ? 'Wi-Fi' : '',
      tcpPort: metaTcpPort,
      udpPort: metaUdpPort,
    );

    final prevSender = await db.getPeer(self.username, sender);
    final isAlreadyDirect = prevSender?.reachability == PeerReachability.directWifi &&
        _hasWifiRouteForPeer(sender);
    var anyDbUpdated = false;
    if (!isAlreadyDirect || prevSender == null) {
      final wrote = await _upsertPeerReachability(
        username: sender,
        displayName: packet.senderName.isNotEmpty ? packet.senderName : sender,
        publicKey: packet.senderPublicKey,
        signingPublicKeyBase64: packet.senderSigningKey,
        avatarBase64: packet.senderAvatarBase64,
        reachability: hops > 1
            ? PeerReachability.meshRelay
            : PeerReachability.directWifi,
        hopCount: hops,
        viaPeerName: hops > 1 ? viaName : null,
        wifiIp: directIp ?? prevSender?.effectiveWifiIp,
        bleDeviceId: prevSender?.effectiveBleDeviceId,
        tcpPort: metaTcpPort,
        udpPort: metaUdpPort,
        markAsFriend: prevSender?.isFriend ?? false,
        notifyUi: false,
      );
      if (wrote) anyDbUpdated = true;
    }

    // Update multi-hop reachability (capped at 40 per packet, throttled DB writes)
    final routesToProcess = packet.routes.length > 40
        ? packet.routes.sublist(0, 40)
        : packet.routes;
    for (final adv in routesToProcess) {
      final remoteId = adv.peerId.trim().toLowerCase();
      if (remoteId.isEmpty || remoteId == self.username) continue;
      final totalHops = adv.hopsAway + hops;
      if (_settings.hopLimit > 0 && totalHops > _settings.hopLimit) {
        continue;
      }
      _recordPeerHeartbeat(remoteId);
      _completeRouteWaiters(remoteId);
      final prevRemote = await db.getPeer(self.username, remoteId);
      final hasDirectRoute =
          prevRemote?.reachability == PeerReachability.directWifi &&
              _hasWifiRouteForPeer(remoteId);
      if (hasDirectRoute) continue;

      final senderLabel =
          packet.senderName.isNotEmpty ? packet.senderName : sender;
      final advTrace = adv.pathTrace.isNotEmpty
          ? '$senderLabel → ${_formatFriendlyPathTrace(adv.pathTrace, excludePeerId: remoteId) ?? adv.pathTrace.join(' → ')}'
          : senderLabel;

      final wrote = await _upsertPeerReachability(
        username: remoteId,
        displayName:
            adv.displayName.isNotEmpty ? adv.displayName : remoteId,
        publicKey: adv.publicKeyBase64,
        avatarBase64: adv.avatarBase64,
        reachability: PeerReachability.meshRelay,
        hopCount: totalHops,
        viaPeerName: advTrace,
        wifiIp: prevRemote?.effectiveWifiIp,
        bleDeviceId: prevRemote?.effectiveBleDeviceId,
        markAsFriend: prevRemote?.isFriend ?? false,
        notifyUi: false,
      );
      if (wrote) anyDbUpdated = true;
    }
    if (anyDbUpdated) {
      onPeersUpdated?.call();
    }
    notifyListeners();
  }

  Future<void> _handleIncomingGroupCreate(
    LocalAccount self,
    MeshPacket packet,
  ) async {
    if (packet.groupId.isEmpty) return;
    final members = MeshGroup.sanitizeMembers(packet.groupMembers).toSet();
    if (!members.contains(self.username.toLowerCase())) return;

    final existing = await db.getGroup(self.username, packet.groupId);
    final mergedMembers = MeshGroup.sanitizeMembers([
      ...?existing?.members,
      ...members,
    ]);
    final meta = _decodeMetadata(packet.metadataJson);
    final metaAdmin = (meta['adminPeerId'] as String?)?.trim().toLowerCase() ?? '';
    final resolvedAdmin = existing != null && existing.effectiveAdminPeerId.isNotEmpty
        ? existing.effectiveAdminPeerId
        : (metaAdmin.isNotEmpty ? metaAdmin : packet.senderId.trim().toLowerCase());
    await db.upsertGroup(
      MeshGroup(
        groupId: packet.groupId,
        ownerUsername: self.username,
        groupName: packet.groupName.isNotEmpty
            ? packet.groupName
            : (existing?.groupName ?? 'Mesh Group'),
        creatorUsername: existing?.creatorUsername ?? packet.senderId,
        adminPeerId: resolvedAdmin,
        members: mergedMembers,
        lastMessagePreview: existing?.lastMessagePreview ?? 'Group created',
        lastActivityMs: existing?.lastActivityMs ?? packet.timestamp,
        unreadCount: existing?.unreadCount ?? 0,
        isMuted: existing?.isMuted ?? false,
      ),
    );
    _appendEvent(
      'Group synced: ${packet.groupName} (${mergedMembers.length} members)',
    );
    onGroupsUpdated?.call();
    notifyListeners();
  }

  Future<void> _handleIncomingGroupDelete(
    LocalAccount self,
    MeshPacket packet,
  ) async {
    final meta = _decodeMetadata(packet.metadataJson);
    final groupId = (packet.groupId.isNotEmpty
            ? packet.groupId
            : (meta['groupId'] as String? ?? ''))
        .trim();
    if (groupId.isEmpty) return;
    final existing = await db.getGroup(self.username, groupId);
    if (existing == null) return;
    final metaAdmin = (meta['adminPeerId'] as String?)?.trim().toLowerCase() ?? '';
    final senderNorm = packet.senderId.trim().toLowerCase();
    final storedAdmin = existing.effectiveAdminPeerId;
    if (storedAdmin.isEmpty || senderNorm != storedAdmin || metaAdmin != storedAdmin) {
      _appendEvent(
        'Ignored unauthorized GROUP_DELETE for $groupId from @$senderNorm',
      );
      return;
    }
    await db.deleteGroupAndChat(
      ownerUsername: self.username,
      groupId: groupId,
    );
    _appendEvent('Group "${existing.groupName}" deleted by admin @$senderNorm');
    onGroupDeleted?.call(groupId);
    onGroupsUpdated?.call();
    notifyListeners();
  }

  Future<void> _handleIncomingGroupMessage(
    LocalAccount self,
    MeshPacket packet,
  ) async {
    if (packet.groupId.isEmpty) return;
    final members = packet.groupMembers
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final existing = await db.getGroup(self.username, packet.groupId);
    if (existing == null && !members.contains(self.username.toLowerCase())) {
      return;
    }

    final env = packet.memberEnvelopes[self.username.toLowerCase()];
    if (env == null) return;

    final kind = MessageKind.values.firstWhere(
      (k) => k.name == packet.messageKind,
      orElse: () => MessageKind.text,
    );

    var clear = '[Encrypted group message]';
    final cipher = env['c'] ?? '';
    final iv = env['iv'] ?? '';
    final alg = env['alg'] ?? '';
    try {
      if (alg == 'b64') {
        clear = utf8.decode(base64Decode(cipher));
      } else if (cipher.isNotEmpty && iv.isNotEmpty && packet.senderPublicKey.isNotEmpty) {
        clear = await CryptoService.decryptFromPeer(
          cipherTextBase64: cipher,
          ivBase64: iv,
          receiverPrivateKeyJson: self.privateKeyJson,
          senderPublicKeyBase64: packet.senderPublicKey,
        );
      }
    } catch (_) {}

    String? mediaPath;
    int fileSize = packet.fileSizeBytes;
    var previewText = clear;
    if (kind == MessageKind.image && clear != '[Encrypted group message]') {
      try {
        final bytes = base64Decode(clear);
        mediaPath = await ImageCompressionService.saveIncomingBytes(
          messageId: packet.packetId,
          bytes: bytes,
        );
        fileSize = bytes.length;
        previewText = 'Photo';
      } catch (_) {}
    } else if (kind == MessageKind.audio && clear != '[Encrypted group message]') {
      try {
        final bytes = base64Decode(clear);
        mediaPath = await ImageCompressionService.voiceNotePath(
          messageId: packet.packetId,
        );
        await File(mediaPath).writeAsBytes(bytes, flush: true);
        fileSize = bytes.length;
        previewText = 'Voice message';
      } catch (_) {}
    }

    final groupKey = 'group:${packet.groupId}';
    await db.insertMessage(
      ChatMessage(
        id: packet.packetId,
        ownerUsername: self.username,
        peerUsername: groupKey,
        senderId: packet.senderId,
        receiverId: packet.groupId,
        content: previewText,
        kind: kind,
        mediaLocalPath: mediaPath,
        timestamp: packet.timestamp,
        isOutgoing: false,
        status: DeliveryStatus.delivered,
        hopCount: packet.hopsTraversed,
        viaPath: packet.visitedNodes.join(' -> '),
        fileSizeBytes: fileSize,
        replyToId: packet.replyToId,
        replyToSender: packet.replyToSender,
        replyToPreview: packet.replyToPreview,
        metadataJson: packet.metadataJson,
      ),
    );
    if (kind == MessageKind.location) {
      final loc = OfflineLocationHelper.parseMetadata(
        packet.metadataJson,
        fallbackText: previewText,
      );
      if (loc != null) {
        unawaited(
          _recordPeerGpsPin(
            self: self,
            senderUsername: packet.senderId.trim().toLowerCase(),
            senderDisplayName: packet.senderName,
            senderAvatarBase64: packet.senderAvatarBase64,
            lat: loc.lat,
            lng: loc.lng,
            accuracy: loc.accuracy,
            altitude: 0.0,
            timestampMs: packet.timestamp,
            hopCount: packet.hopsTraversed,
            viaPeerName: packet.visitedNodes.length > 1
                ? packet.visitedNodes[packet.visitedNodes.length - 1]
                : null,
          ),
        );
      }
    }

    final mergedMembers = MeshGroup.sanitizeMembers([
      ...?existing?.members,
      ...members,
    ]);
    final unread = _activeChatPeerId == groupKey
        ? 0
        : (existing?.unreadCount ?? 0) + 1;
    await db.upsertGroup(
      MeshGroup(
        groupId: packet.groupId,
        ownerUsername: self.username,
        groupName: packet.groupName.isNotEmpty
            ? packet.groupName
            : (existing?.groupName ?? 'Mesh Group'),
        creatorUsername: existing?.creatorUsername ?? packet.senderId,
        adminPeerId: existing?.effectiveAdminPeerId ?? packet.senderId,
        members: mergedMembers,
        lastMessagePreview: '@${packet.senderId}: ${_previewForKind(kind, previewText)}',
        lastActivityMs: packet.timestamp,
        unreadCount: unread,
        isMuted: existing?.isMuted ?? false,
      ),
    );

    _sendAck(self, packet, '');
    onMessagesUpdated?.call(groupKey);
    onGroupsUpdated?.call();
    if (existing?.isMuted != true) {
      final resolvedGroupName = packet.groupName.isNotEmpty
          ? packet.groupName
          : (existing?.groupName ?? 'Mesh Group');
      final senderLabel = packet.senderName.isNotEmpty
          ? packet.senderName
          : '@${packet.senderId}';
      onIncomingMessageNotification?.call(
        IncomingNotificationEvent(
          conversationKey: groupKey,
          senderUsername: packet.senderId,
          senderDisplayName: senderLabel,
          groupName: resolvedGroupName,
          isGroup: true,
          title: '$resolvedGroupName ($senderLabel)',
          body: _previewForKind(kind, previewText),
          kind: kind,
        ),
      );
    }
    notifyListeners();
  }

  Future<void> _handleIncomingVideoStart(
    LocalAccount self,
    MeshPacket packet,
    String? directSocketIp,
  ) async {
    _removedFriendIds.remove(packet.senderId);
    _clearTypingForSender(packet.senderId, groupId: packet.groupId);
    final isFile = packet.type == MeshPacketType.fileStart ||
        packet.messageKind == MessageKind.file.name;
    final fileName = packet.fileName.isNotEmpty
        ? packet.fileName
        : (isFile ? 'attachment.bin' : 'video.mp4');

    // Unknown Media Protection: block heavy media auto-downloads from unaccepted 1-on-1 strangers
    if (packet.groupId.isEmpty) {
      final existingPeer = await db.getPeer(self.username, packet.senderId);
      if (existingPeer?.isFriend != true) {
        _appendEvent(
          'Blocked heavy ${isFile ? "file" : "video"} "$fileName" from unverified peer @${packet.senderId} (accept Message Request first)',
        );
        notifyListeners();
        return;
      }
    }

    final msgId = packet.packetId;
    final convKey = packet.groupId.isNotEmpty
        ? 'group:${packet.groupId}'
        : packet.senderId;
    final msgKind = isFile ? MessageKind.file : MessageKind.video;
    final destPath = isFile
        ? await ImageCompressionService.fileDestinationPath(
            messageId: msgId,
            fileName: fileName,
          )
        : await ImageCompressionService.videoDestinationPath(
            messageId: msgId,
            fileName: fileName,
          );
    final partPath = await ImageCompressionService.partialMediaPath(
      messageId: msgId,
      fileName: fileName,
    );
    final ckptPath = '$destPath.ckpt.json';
    var resumedChunks = 0;
    var resumedBytes = 0;
    final clampedTotalChunks = packet.totalChunks.clamp(1, 500000);
    try {
      final partFile = File(partPath);
      final ckptFile = File(ckptPath);
      var canResume = false;
      if (await partFile.exists() && await ckptFile.exists()) {
        final decoded = jsonDecode(await ckptFile.readAsString());
        if (decoded is Map) {
          final savedMsgId = decoded['messageId'] as String? ?? '';
          final savedChunks = (decoded['receivedChunks'] as num?)?.toInt() ?? 0;
          final savedBytes = (decoded['byteLength'] as num?)?.toInt() ?? -1;
          final actualLen = await partFile.length();
          if (savedMsgId == msgId &&
              savedChunks > 0 &&
              savedChunks < clampedTotalChunks &&
              savedBytes == actualLen) {
            resumedChunks = savedChunks;
            resumedBytes = actualLen;
            canResume = true;
          }
        }
      }
      if (!canResume) {
        if (await partFile.exists()) await partFile.delete();
        if (await ckptFile.exists()) await ckptFile.delete();
        await partFile.create(recursive: true);
      }
    } catch (_) {}

    if (!isFile && packet.thumbnailBase64.isNotEmpty) {
      try {
        await ImageCompressionService.saveVideoThumbnailBytes(
          videoPath: destPath,
          jpegBytes: base64Decode(packet.thumbnailBase64),
        );
      } catch (_) {}
    }

    _cancelledTransferIds.remove(msgId);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final transfer = _IncomingVideoTransfer(
      messageId: msgId,
      senderId: packet.senderId,
      senderName: packet.senderName,
      senderPublicKey: packet.senderPublicKey,
      senderAvatarBase64: packet.senderAvatarBase64,
      groupId: packet.groupId,
      groupName: packet.groupName,
      fileName: fileName,
      fileSizeBytes: packet.fileSizeBytes,
      kind: msgKind,
      destPath: destPath,
      partPath: partPath,
      ckptPath: ckptPath,
      totalChunks: clampedTotalChunks,
      selectedSegments: packet.selectedSegments,
      replyToId: packet.replyToId,
      replyToSender: packet.replyToSender,
      replyToPreview: packet.replyToPreview,
      receivedChunks: resumedChunks,
      receivedBytes: resumedBytes,
    )
      ..lastSpeedSampleMs = nowMs
      ..lastSpeedSampleBytes = resumedBytes
      ..isPaused = _pausedTransferIds.contains(msgId);

    _incomingVideoTransfers[msgId] = transfer;
    _transferProgress[msgId] =
        (resumedChunks / clampedTotalChunks).clamp(0.01, 0.99);
    _transferDetails[msgId] = TransferProgressInfo(
      transferId: msgId,
      fileName: fileName,
      totalBytes: packet.fileSizeBytes,
      transferredBytes: resumedBytes,
      speedBytesPerSec: 0.0,
      isOutgoing: false,
      isPaused: transfer.isPaused,
      partialFilePath: partPath,
      playableBytes: resumedBytes,
      selectedSegments: packet.selectedSegments,
    );

    if (resumedChunks == 0 || await db.getMessageById(self.username, msgId) == null) {
      await db.insertMessage(
        ChatMessage(
          id: msgId,
          ownerUsername: self.username,
          peerUsername: convKey,
          senderId: packet.senderId,
          receiverId: packet.groupId.isNotEmpty ? packet.groupId : self.username,
          content: fileName,
          kind: msgKind,
          mediaLocalPath: partPath,
          timestamp: packet.timestamp,
          isOutgoing: false,
          status: DeliveryStatus.pending,
          hopCount: packet.hopsTraversed,
          viaPath: packet.visitedNodes.join(' -> '),
          fileSizeBytes: packet.fileSizeBytes,
          replyToId: packet.replyToId,
          replyToSender: packet.replyToSender,
          replyToPreview: packet.replyToPreview,
          metadataJson: packet.metadataJson,
        ),
      );
    }

    if (packet.groupId.isNotEmpty) {
      final grp = await db.getGroup(self.username, packet.groupId);
      if (grp != null) {
        final unread = _activeChatPeerId == convKey ? 0 : grp.unreadCount + 1;
        await db.upsertGroup(
          grp.copyWith(
            lastMessagePreview: '@${packet.senderId}: ${isFile ? "📎 $fileName" : "Video"}',
            lastActivityMs: packet.timestamp,
            unreadCount: unread,
          ),
        );
        onGroupsUpdated?.call();
      }
    } else {
      final existingPeer = await db.getPeer(self.username, packet.senderId);
      final unread = _activeChatPeerId == packet.senderId
          ? 0
          : (existingPeer?.unreadCount ?? 0) + 1;
      final resolvedVideoWifi = directSocketIp ??
          packet.senderIp ??
          _resolveLockedWifiIp(packet.senderId) ??
          existingPeer?.effectiveWifiIp;
      await db.upsertPeer(
        PeerContact(
          ownerUsername: self.username,
          username: packet.senderId,
          displayName: packet.senderName,
          publicKeyBase64: packet.senderPublicKey,
          avatarBase64: packet.senderAvatarBase64.isNotEmpty
              ? packet.senderAvatarBase64
              : (existingPeer?.avatarBase64 ?? ''),
          isFriend: existingPeer?.isFriend ?? false,
          reachability: PeerReachability.directWifi,
          hopCount: packet.hopsTraversed,
          wifiIp: resolvedVideoWifi,
          bleDeviceId: existingPeer?.effectiveBleDeviceId,
          lastIpAddress: resolvedVideoWifi,
          deviceAddress: existingPeer?.deviceAddress,
          lastMessagePreview: isFile ? '📎 $fileName' : 'Video',
          lastSeenMs: packet.timestamp,
          unreadCount: unread,
          isMuted: existingPeer?.isMuted ?? false,
        ),
      );
    }
    _appendEvent(
      'Receiving ${isFile ? "file" : "video"} "$fileName" from @${packet.senderId}...',
    );
    onMessagesUpdated?.call(convKey);
    onPeersUpdated?.call();
    notifyListeners();
  }

  Future<void> _handleIncomingVideoChunk(
    LocalAccount self,
    MeshPacket packet,
    String? directSocketIp,
  ) async {
    final msgId = packet.ackForPacketId;
    if (_cancelledTransferIds.contains(msgId)) return;
    final transfer = _incomingVideoTransfers[msgId];
    if (transfer == null || transfer.isCancelled) return;
    if (packet.chunkIndex < transfer.receivedChunks &&
        transfer.selectedSegments.isEmpty) {
      return;
    }

    try {
      final chunkBytes = packet.iv == 'plain'
          ? base64Decode(packet.encryptedPayload)
          : await CryptoService.decryptBytesFromPeer(
              cipherTextBase64: packet.encryptedPayload,
              ivBase64: packet.iv,
              receiverPrivateKeyJson: self.privateKeyJson,
              senderPublicKeyBase64: packet.senderPublicKey,
            );
      final partFile = File(transfer.partPath);
      final shouldFlush = transfer.receivedChunks % 8 == 0;
      await partFile.writeAsBytes(
        chunkBytes,
        mode: FileMode.append,
        flush: shouldFlush,
      );
      transfer.receivedChunks++;
      transfer.receivedBytes += chunkBytes.length;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final dtMs = nowMs - transfer.lastSpeedSampleMs;
      if (dtMs >= 450) {
        final dBytes = transfer.receivedBytes - transfer.lastSpeedSampleBytes;
        transfer.currentSpeedBytesPerSec = dBytes > 0 ? (dBytes * 1000.0) / dtMs : 0.0;
        transfer.lastSpeedSampleMs = nowMs;
        transfer.lastSpeedSampleBytes = transfer.receivedBytes;
      }

      _transferProgress[msgId] =
          (transfer.receivedChunks / transfer.totalChunks).clamp(0.0, 1.0);
      _transferDetails[msgId] = TransferProgressInfo(
        transferId: msgId,
        fileName: transfer.fileName,
        totalBytes: transfer.fileSizeBytes,
        transferredBytes: transfer.receivedBytes,
        speedBytesPerSec: transfer.currentSpeedBytesPerSec,
        isOutgoing: false,
        isPaused: transfer.isPaused,
        isCancelled: transfer.isCancelled,
        partialFilePath: transfer.partPath,
        playableBytes: transfer.receivedBytes,
        selectedSegments: transfer.selectedSegments,
      );

      if (transfer.receivedChunks == 1 || transfer.receivedChunks % 24 == 0) {
        unawaited(
          db.updateMessageMedia(
            messageId: msgId,
            mediaLocalPath: transfer.partPath,
            status: DeliveryStatus.pending,
          ),
        );
      }

      if (transfer.receivedChunks % 16 == 0 &&
          transfer.receivedChunks < transfer.totalChunks) {
        try {
          final currentLen = await partFile.length();
          await File(transfer.ckptPath).writeAsString(
            jsonEncode({
              'messageId': msgId,
              'receivedChunks': transfer.receivedChunks,
              'byteLength': currentLen,
              'selectedSegments': transfer.selectedSegments,
            }),
            flush: false,
          );
        } catch (_) {}
      }

      final completedFullFile = transfer.selectedSegments.isEmpty
          ? (transfer.receivedChunks >= transfer.totalChunks)
          : (transfer.fileSizeBytes > 0 &&
              transfer.receivedBytes >= transfer.fileSizeBytes);
      if (completedFullFile) {
        _incomingVideoTransfers.remove(msgId);
        _transferProgress.remove(msgId);
        _transferDetails.remove(msgId);
        try {
          final ckptFile = File(transfer.ckptPath);
          if (await ckptFile.exists()) await ckptFile.delete();
        } catch (_) {}

        if (await File(transfer.destPath).exists()) {
          await File(transfer.destPath).delete();
        }
        await partFile.rename(transfer.destPath);
        _scheduleP2pTransferRelease();

        if (transfer.kind == MessageKind.video &&
            !await File(
              ImageCompressionService.thumbnailPathForVideo(transfer.destPath),
            ).exists()) {
          final thumb =
              await PlatformBridge.getVideoThumbnail(transfer.destPath);
          if (thumb != null) {
            await ImageCompressionService.saveVideoThumbnailBytes(
              videoPath: transfer.destPath,
              jpegBytes: thumb,
            );
          }
        }

        await db.updateMessageMedia(
          messageId: msgId,
          mediaLocalPath: transfer.destPath,
          status: DeliveryStatus.delivered,
        );
        final ack = MeshPacket(
          type: MeshPacketType.ack,
          senderId: self.username,
          senderName: self.displayName,
          senderPublicKey: self.publicKeyBase64,
          senderAvatarBase64: self.avatarBase64,
          receiverId: packet.senderId,
          hopCount: 0,
          maxHops: _effectiveOutgoingMaxHops,
          visitedNodes: [self.username],
          pathTrace: [self.username.toLowerCase()],
          senderIp: _localIp,
          senderTcpPort: activeTcpPort,
          senderUdpPort: activeUdpPort,
          groupId: transfer.groupId,
          ackForPacketId: msgId,
        );
        _router.markPacketSeenLocally(ack.packetId);
        final links =
            _router.resolveOutboundLinks(targetPeerId: packet.senderId);
        for (final l in links) {
          _sendFrame(l, ack.toJsonBytes());
        }
        unawaited(
          _sendPacketToDirectTarget(
            packet.senderId,
            ack,
            fallbackIp: directSocketIp ?? packet.senderIp,
          ),
        );
        final convKey = transfer.groupId.isNotEmpty
            ? 'group:${transfer.groupId}'
            : packet.senderId;
        _appendEvent(
          '${transfer.kind == MessageKind.file ? "File" : "Video"} "${transfer.fileName}" received from @${packet.senderId}',
        );
        onMessagesUpdated?.call(convKey);
        onPeersUpdated?.call();
        final senderLabel =
            packet.senderName.isNotEmpty ? packet.senderName : '@${packet.senderId}';
        onIncomingMessageNotification?.call(
          IncomingNotificationEvent(
            conversationKey: convKey,
            senderUsername: packet.senderId,
            senderDisplayName: senderLabel,
            groupName: transfer.groupName,
            isGroup: transfer.groupId.isNotEmpty,
            title: transfer.groupId.isNotEmpty
                ? '${transfer.groupName.isNotEmpty ? transfer.groupName : "Mesh Group"} ($senderLabel)'
                : senderLabel,
            body: _previewForKind(transfer.kind, transfer.fileName),
            kind: transfer.kind,
          ),
        );
      } else if (transfer.receivedChunks % 2 == 0 ||
          transfer.receivedChunks == 1) {
        notifyListeners();
      }
    } catch (e) {
      _incomingVideoTransfers.remove(msgId);
      _transferProgress.remove(msgId);
      _appendEvent('Transfer receive failed: $e');
      notifyListeners();
    }
  }

  void _sendAck(LocalAccount self, MeshPacket original, String fromLinkId) {
    final ack = MeshPacket(
      type: MeshPacketType.ack,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      senderAvatarBase64: self.avatarBase64,
      receiverId: original.senderId,
      hopCount: 0,
      maxHops: _effectiveOutgoingMaxHops,
      visitedNodes: [self.username],
      pathTrace: [self.username.toLowerCase()],
      senderIp: _localIp,
      senderTcpPort: activeTcpPort,
      senderUdpPort: activeUdpPort,
      groupId: original.groupId,
      ackForPacketId: original.packetId,
    );
    _router.markPacketSeenLocally(ack.packetId);
    final targets = _router.resolveOutboundLinks(targetPeerId: original.senderId);
    final links = targets.isNotEmpty
        ? targets
        : (fromLinkId.isNotEmpty &&
                !fromLinkId.startsWith('ble:') &&
                !fromLinkId.startsWith('udp:')
            ? [fromLinkId]
            : <String>[]);
    var sentTcp = false;
    for (final link in links) {
      if (_sendFrame(link, ack.toJsonBytes())) sentTcp = true;
    }
    final fallbackIp = _extractIpFromLinkId(fromLinkId) ?? original.senderIp;
    final hasDirectIp =
        _resolvePeerDirectTarget(original.senderId) != null ||
            _isValidIpv4(fallbackIp);
    if (hasDirectIp) {
      unawaited(
        _sendPacketToDirectTarget(
          original.senderId,
          ack,
          fallbackIp: fallbackIp,
        ),
      );
      sentTcp = true;
    }
    if (!sentTcp && fromLinkId.startsWith('ble:')) {
      final devId = fromLinkId.substring(4);
      if (devId.isNotEmpty) {
        unawaited(
          _bleService.sendJsonFrame(
            devId,
            {'t': 'mesh_pkt', 'pkt': ack.toJson()},
            allowConnect: true,
          ),
        );
        return;
      }
    }
    if (!sentTcp) {
      unawaited(
        _bleService.broadcastRawFrameToBleOnlyPeers({
          't': 'mesh_pkt',
          'pkt': ack.toJson(),
        }),
      );
    }
  }

  Future<void> sendTextMessage(
    String targetPeerId,
    String plaintext, {
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    _removedFriendIds.remove(targetPeerId);
    await _sendEncrypted(
      targetPeerId: targetPeerId,
      kind: MessageKind.text,
      displayContent: plaintext,
      rawPayload: plaintext,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
    );
  }

  Future<void> sendImageMessage(
    String targetPeerId,
    String sourcePath, {
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    _removedFriendIds.remove(targetPeerId);
    final msgId = const Uuid().v4();
    final compressed = await ImageCompressionService.compressAndSave(
      sourcePath: sourcePath,
      messageId: msgId,
    );
    if (compressed == null) return;
    await _sendEncrypted(
      targetPeerId: targetPeerId,
      kind: MessageKind.image,
      displayContent: 'Photo',
      rawPayload: base64Encode(compressed.jpegBytes),
      mediaLocalPath: compressed.localPath,
      forcedId: msgId,
      fileSizeBytes: compressed.jpegBytes.length,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
    );
  }

  Future<void> sendVoiceNoteMessage(
    String targetPeerId, {
    required String localPath,
    required int durationMs,
    int fileSizeBytes = 0,
    List<int>? waveform,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final file = File(localPath);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return;
    _removedFriendIds.remove(targetPeerId);
    final msgId = const Uuid().v4();
    final meta = jsonEncode({
      'durationMs': durationMs,
      if (waveform != null) 'waveform': waveform,
    });
    await _sendEncrypted(
      targetPeerId: targetPeerId,
      kind: MessageKind.audio,
      displayContent: 'Voice message',
      rawPayload: base64Encode(bytes),
      mediaLocalPath: localPath,
      forcedId: msgId,
      fileSizeBytes: fileSizeBytes > 0 ? fileSizeBytes : bytes.length,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
      metadataJson: meta,
    );
  }

  Future<void> sendLocationMessage(
    String targetPeerId, {
    required double lat,
    required double lng,
    double accuracy = 0.0,
    String label = '',
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    _removedFriendIds.remove(targetPeerId);
    final coords = '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
    final meta = jsonEncode({
      'lat': lat,
      'lng': lng,
      'accuracy': accuracy,
      'label': label,
    });
    await _sendEncrypted(
      targetPeerId: targetPeerId,
      kind: MessageKind.location,
      displayContent: label.isNotEmpty ? '$label ($coords)' : coords,
      rawPayload: coords,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
      metadataJson: meta,
    );
  }

  Future<void> sendPollMessage(
    String targetPeerId, {
    required String question,
    required List<String> options,
    bool allowMultiple = false,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    _removedFriendIds.remove(targetPeerId);
    final msgId = const Uuid().v4();
    final meta = jsonEncode({
      'question': question,
      'options': options,
      'allowMultiple': allowMultiple,
      'votes': <String, List<int>>{},
    });
    await _sendEncrypted(
      targetPeerId: targetPeerId,
      kind: MessageKind.poll,
      displayContent: question,
      rawPayload: question,
      forcedId: msgId,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
      metadataJson: meta,
    );
  }

  Future<List<MediaSegmentInfo>> inspectMediaSegments(
    String sourcePath,
    String targetConversationKey,
  ) async {
    final file = File(sourcePath);
    if (!await file.exists()) return const [];
    final totalSize = await file.length();
    if (totalSize <= 0) return const [];
    final segSize = MeshPacket.relaySegmentSizeBytes;
    final totalSegments = (totalSize / segSize).ceil().clamp(1, 50);
    final fileName = p.basename(sourcePath);
    final ckptKey =
        'seg_ckpt_${fileName}_${totalSize}_${targetConversationKey.trim().toLowerCase()}';
    final completed = <int>{};
    final partialSent = <int, int>{};
    try {
      final raw = await db.getSetting(ckptKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final doneList = decoded['completed'] as List<dynamic>? ?? const [];
          for (final item in doneList) {
            if (item is num) completed.add(item.toInt());
          }
          final partialMap = decoded['partial'] as Map<String, dynamic>? ?? const {};
          for (final e in partialMap.entries) {
            final idx = int.tryParse(e.key);
            final bytes = (e.value as num?)?.toInt();
            if (idx != null && bytes != null) {
              partialSent[idx] = bytes;
            }
          }
        }
      }
    } catch (_) {}

    final list = <MediaSegmentInfo>[];
    for (var s = 0; s < totalSegments; s++) {
      final start = s * segSize;
      final end = math.min(totalSize, (s + 1) * segSize);
      final size = end - start;
      final isDone = completed.contains(s);
      final sent = isDone ? size : (partialSent[s] ?? 0).clamp(0, size);
      list.add(
        MediaSegmentInfo(
          segmentIndex: s,
          startByte: start,
          endByte: end,
          sizeBytes: size,
          sentBytes: sent,
          isAlreadySent: isDone,
          isPartial: !isDone && sent > 0,
          selected: !isDone,
        ),
      );
    }
    if (list.isNotEmpty && list.every((seg) => !seg.selected)) {
      list[0] = list[0].copyWith(selected: true);
    }
    return list;
  }

  Future<void> _recordSegmentProgress({
    required String fileName,
    required int totalSize,
    required String conversationKey,
    required int segmentIndex,
    required int sentBytesInSegment,
    required bool segmentCompleted,
  }) async {
    final ckptKey =
        'seg_ckpt_${fileName}_${totalSize}_${conversationKey.trim().toLowerCase()}';
    try {
      final raw = await db.getSetting(ckptKey);
      final completed = <int>{};
      final partial = <String, int>{};
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final x in (decoded['completed'] as List<dynamic>? ?? const [])) {
            if (x is num) completed.add(x.toInt());
          }
          final pMap = decoded['partial'] as Map<String, dynamic>? ?? const {};
          for (final e in pMap.entries) {
            if (e.value is num) partial[e.key] = (e.value as num).toInt();
          }
        }
      }
      if (segmentCompleted) {
        completed.add(segmentIndex);
        partial.remove(segmentIndex.toString());
      } else {
        partial[segmentIndex.toString()] = sentBytesInSegment;
      }
      await db.setSetting(
        ckptKey,
        jsonEncode({
          'completed': completed.toList()..sort(),
          'partial': partial,
        }),
      );
    } catch (_) {}
  }

  Future<String?> sendVideoMessage(
    String targetPeerId,
    String sourcePath, {
    List<int>? selectedSegments,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final self = _account;
    if (self == null) return 'Not signed in';
    final srcFile = File(sourcePath);
    if (!await srcFile.exists()) return 'Selected video file was not found';
    final sizeBytes = await srcFile.length();
    if (sizeBytes <= 0) return 'Selected video is empty';
    if (sizeBytes > MeshPacket.maxFileSizeBytes) {
      return 'Video exceeds 500 MB offline Wi-Fi limit';
    }

    _removedFriendIds.remove(targetPeerId);
    final msgId = const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final fileName = p.basename(sourcePath);
    final localPath = await ImageCompressionService.copyVideoToChatMedia(
      sourcePath: sourcePath,
      messageId: msgId,
    );

    var thumbBase64 = '';
    final thumbBytes = await PlatformBridge.getVideoThumbnail(localPath);
    if (thumbBytes != null && thumbBytes.isNotEmpty) {
      await ImageCompressionService.saveVideoThumbnailBytes(
        videoPath: localPath,
        jpegBytes: thumbBytes,
      );
      thumbBase64 = base64Encode(thumbBytes);
    }

    final peer = await db.getPeer(self.username, targetPeerId);
    var route = _router.getRoute(targetPeerId);
    final lockedIp =
        _resolveLockedWifiIp(targetPeerId) ?? peer?.effectiveWifiIp;

    await db.insertMessage(
      ChatMessage(
        id: msgId,
        ownerUsername: self.username,
        peerUsername: targetPeerId,
        senderId: self.username,
        receiverId: targetPeerId,
        content: fileName,
        kind: MessageKind.video,
        mediaLocalPath: localPath,
        timestamp: now,
        isOutgoing: true,
        status: DeliveryStatus.pending,
        hopCount: route?.hopCount ?? 1,
        viaPath: route?.viaNodeName ?? 'Wi-Fi TCP',
        fileSizeBytes: sizeBytes,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
      ),
    );

    await db.upsertPeer(
      PeerContact(
        ownerUsername: self.username,
        username: targetPeerId,
        displayName: peer?.displayName ?? route?.displayName ?? targetPeerId,
        publicKeyBase64: (route?.publicKeyBase64.isNotEmpty == true)
            ? route!.publicKeyBase64
            : (peer?.publicKeyBase64 ?? ''),
        avatarBase64: peer?.avatarBase64 ?? route?.avatarBase64 ?? '',
        isFriend: true,
        reachability: peer?.reachability ?? PeerReachability.offline,
        hopCount: route?.hopCount ?? 0,
        viaPeerName: route?.viaNodeName,
        wifiIp: lockedIp,
        bleDeviceId: peer?.effectiveBleDeviceId,
        lastIpAddress: lockedIp,
        deviceAddress: peer?.deviceAddress,
        lastMessagePreview: '🎥 Video: $fileName',
        lastSeenMs: now,
        isMuted: peer?.isMuted ?? false,
      ),
    );
    onMessagesUpdated?.call(targetPeerId);
    onPeersUpdated?.call();

    unawaited(
      _streamVideoOverTcp(
        self: self,
        targetPeerId: targetPeerId,
        messageId: msgId,
        localPath: localPath,
        fileName: fileName,
        fileSizeBytes: sizeBytes,
        thumbnailBase64: thumbBase64,
        timestamp: now,
        selectedSegments: selectedSegments,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
      ),
    );
    return null;
  }

  Future<String?> sendFileMessage(
    String targetPeerId,
    String sourcePath, {
    List<int>? selectedSegments,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final self = _account;
    if (self == null) return 'Not signed in';
    final srcFile = File(sourcePath);
    if (!await srcFile.exists()) return 'Selected file was not found';
    final sizeBytes = await srcFile.length();
    if (sizeBytes <= 0) return 'Selected file is empty';
    if (sizeBytes > MeshPacket.maxFileSizeBytes) {
      return 'File exceeds 500 MB offline Wi-Fi limit';
    }

    _removedFriendIds.remove(targetPeerId);
    final msgId = const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final fileName = p.basename(sourcePath);
    final localPath = await ImageCompressionService.copyFileToChatMedia(
      sourcePath: sourcePath,
      messageId: msgId,
      preferredFileName: fileName,
    );

    final peer = await db.getPeer(self.username, targetPeerId);
    final route = _router.getRoute(targetPeerId);
    final lockedIp =
        _resolveLockedWifiIp(targetPeerId) ?? peer?.effectiveWifiIp;

    await db.insertMessage(
      ChatMessage(
        id: msgId,
        ownerUsername: self.username,
        peerUsername: targetPeerId,
        senderId: self.username,
        receiverId: targetPeerId,
        content: fileName,
        kind: MessageKind.file,
        mediaLocalPath: localPath,
        timestamp: now,
        isOutgoing: true,
        status: DeliveryStatus.pending,
        hopCount: route?.hopCount ?? 1,
        viaPath: route?.viaNodeName ?? 'Wi-Fi TCP',
        fileSizeBytes: sizeBytes,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
      ),
    );

    await db.upsertPeer(
      PeerContact(
        ownerUsername: self.username,
        username: targetPeerId,
        displayName: peer?.displayName ?? route?.displayName ?? targetPeerId,
        publicKeyBase64: (route?.publicKeyBase64.isNotEmpty == true)
            ? route!.publicKeyBase64
            : (peer?.publicKeyBase64 ?? ''),
        avatarBase64: peer?.avatarBase64 ?? route?.avatarBase64 ?? '',
        isFriend: true,
        reachability: peer?.reachability ?? PeerReachability.offline,
        hopCount: route?.hopCount ?? 0,
        viaPeerName: route?.viaNodeName,
        wifiIp: lockedIp,
        bleDeviceId: peer?.effectiveBleDeviceId,
        lastIpAddress: lockedIp,
        deviceAddress: peer?.deviceAddress,
        lastMessagePreview: '📎 $fileName',
        lastSeenMs: now,
        isMuted: peer?.isMuted ?? false,
      ),
    );
    onMessagesUpdated?.call(targetPeerId);
    onPeersUpdated?.call();

    unawaited(
      _streamVideoOverTcp(
        self: self,
        targetPeerId: targetPeerId,
        messageId: msgId,
        localPath: localPath,
        fileName: fileName,
        fileSizeBytes: sizeBytes,
        thumbnailBase64: '',
        timestamp: now,
        isFile: true,
        selectedSegments: selectedSegments,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
      ),
    );
    return null;
  }

  Future<void> _streamVideoOverTcp({
    required LocalAccount self,
    required String targetPeerId,
    required String messageId,
    required String localPath,
    required String fileName,
    required int fileSizeBytes,
    required String thumbnailBase64,
    required int timestamp,
    String groupId = '',
    String groupName = '',
    bool isFile = false,
    List<int>? selectedSegments,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    if (groupId.isEmpty && _transferProgress.containsKey(messageId)) return;
    _cancelledTransferIds.remove(messageId);
    final peer = await db.getPeer(self.username, targetPeerId);
    var route = _router.getRoute(targetPeerId);
    final discPeer = _discoveredPeers[targetPeerId.trim().toLowerCase()];
    var targetPubKey = (route?.publicKeyBase64.isNotEmpty == true)
        ? route!.publicKeyBase64
        : (peer?.publicKeyBase64.isNotEmpty == true
            ? peer!.publicKeyBase64
            : (discPeer?.publicKeyBase64 ?? ''));
    var directTarget = _resolvePeerDirectTarget(targetPeerId, peerHint: peer);
    final lockedIp =
        directTarget?.ip ?? _resolveLockedWifiIp(targetPeerId) ?? peer?.effectiveWifiIp;
    final targetTcpPort = directTarget?.tcpPort ?? meshTcpPort;

    var links = _router
        .resolveOutboundLinks(targetPeerId: targetPeerId)
        .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
        .toList();

    if ((links.isEmpty || targetPubKey.isEmpty) &&
        lockedIp != null &&
        _isValidIpv4(lockedIp)) {
      await _connectTcpAndWaitRoute(lockedIp, targetPeerId, port: targetTcpPort);
      route = _router.getRoute(targetPeerId);
      if (targetPubKey.isEmpty) {
        targetPubKey = route?.publicKeyBase64 ?? '';
      }
      links = _router
          .resolveOutboundLinks(targetPeerId: targetPeerId)
          .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
          .toList();
    }

    final canDirectIp = lockedIp != null && _isValidIpv4(lockedIp);
    if (links.isEmpty && !canDirectIp) {
      _appendEvent(
        '${isFile ? "File" : "Video"} queued until @$targetPeerId connects over Wi-Fi',
      );
      return;
    }
    if (route != null &&
        route.hopCount > MeshRouter.maxHeavyMediaHops &&
        links.isEmpty &&
        !canDirectIp) {
      _appendEvent(
        'Skipped heavy ${isFile ? "file" : "video"} stream to @$targetPeerId (${route.hopCount} hops without cached link)',
      );
      return;
    }
    final mediaMaxHops = _effectiveHeavyMediaMaxHops;

    Socket? directStreamSocket;
    Future<bool> sendStreamBytes(List<int> payloadBytes) async {
      var sent = false;
      for (final link in links) {
        if (_sendFrame(link, payloadBytes)) sent = true;
      }
      if (directStreamSocket != null) {
        try {
          final header = Uint8List(4);
          ByteData.sublistView(header)
              .setInt32(0, payloadBytes.length, Endian.big);
          directStreamSocket!.add(header);
          directStreamSocket!.add(payloadBytes);
          await directStreamSocket!.flush().timeout(const Duration(seconds: 4));
          sent = true;
        } catch (_) {
          try {
            directStreamSocket?.destroy();
          } catch (_) {}
          directStreamSocket = null;
        }
      }
      return sent;
    }

    try {
      if (links.isEmpty && canDirectIp) {
        try {
          directStreamSocket = await Socket.connect(
            lockedIp,
            targetTcpPort,
            timeout: const Duration(seconds: 3),
          );
          try {
            directStreamSocket?.setOption(SocketOption.tcpNoDelay, true);
          } catch (_) {}
        } catch (_) {
          directStreamSocket = null;
        }
      }
      if (links.isEmpty && directStreamSocket == null) {
        _appendEvent(
          '${isFile ? "File" : "Video"} queued — could not reach @$targetPeerId on $lockedIp:$targetTcpPort',
        );
        return;
      }

      final srcFile = File(localPath);
      if (!await srcFile.exists()) {
        _appendEvent('${isFile ? "File" : "Video"} source file missing');
        return;
      }
      final totalLen = await srcFile.length();
      const chunkBytes = 180 * 1024;
      final totalChunks = (totalLen / chunkBytes).ceil().clamp(1, 500000);
      final totalSegments =
          (totalLen / MeshPacket.relaySegmentSizeBytes).ceil().clamp(1, 50);
      final selectedSet = (selectedSegments != null &&
              selectedSegments.isNotEmpty &&
              selectedSegments.length < totalSegments)
          ? selectedSegments.toSet()
          : null;
      final sendCkptFile =
          File('$localPath.${targetPeerId.hashCode}.send_ckpt.json');
      var startChunk = 0;
      try {
        if (await sendCkptFile.exists()) {
          final rawCkpt = jsonDecode(await sendCkptFile.readAsString());
          if (rawCkpt is Map && rawCkpt['messageId'] == messageId) {
            final nextIdx = (rawCkpt['nextChunk'] as num?)?.toInt() ?? 0;
            if (nextIdx > 0 && nextIdx < totalChunks) {
              startChunk = nextIdx;
            }
          }
        }
      } catch (_) {}

      final convKey = groupId.isNotEmpty ? 'group:$groupId' : targetPeerId;
      var transferredBytes = startChunk * chunkBytes;
      var lastSampleMs = DateTime.now().millisecondsSinceEpoch;
      var lastSampleBytes = transferredBytes;
      var currentSpeed = 0.0;

      _transferProgress[messageId] =
          (startChunk / totalChunks).clamp(0.02, 0.99);
      _transferDetails[messageId] = TransferProgressInfo(
        transferId: messageId,
        fileName: fileName,
        totalBytes: totalLen,
        transferredBytes: transferredBytes,
        speedBytesPerSec: 0.0,
        isOutgoing: true,
        isPaused: _pausedTransferIds.contains(messageId),
        selectedSegments: selectedSegments ?? const [],
      );
      notifyListeners();

      final startPkt = MeshPacket(
        packetId: messageId,
        type: isFile ? MeshPacketType.fileStart : MeshPacketType.videoStart,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        senderAvatarBase64: self.avatarBase64,
        receiverId: targetPeerId,
        hopCount: 0,
        maxHops: mediaMaxHops,
        visitedNodes: [self.username],
        senderIp: _localIp,
        senderTcpPort: activeTcpPort,
        senderUdpPort: activeUdpPort,
        fileName: fileName,
        fileSizeBytes: fileSizeBytes,
        totalChunks: totalChunks,
        segmentIndex: 0,
        totalSegments: totalSegments,
        selectedSegments: selectedSegments ?? const [],
        thumbnailBase64: thumbnailBase64,
        groupId: groupId,
        groupName: groupName,
        messageKind: isFile ? MessageKind.file.name : MessageKind.video.name,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
        timestamp: timestamp,
      );
      _router.markPacketSeenLocally(startPkt.packetId);
      final startBytes = startPkt.toJsonBytes();
      if (!await sendStreamBytes(startBytes)) {
        _transferProgress.remove(messageId);
        _transferDetails.remove(messageId);
        notifyListeners();
        return;
      }
      _emitWakeupPulseForFlag(wakeFlagMedia, durationMs: 5500);

      var wasCancelled = false;
      var lastSegSent = -1;
      var segBytesSent = 0;
      RandomAccessFile? raf;
      try {
        raf = await srcFile.open(mode: FileMode.read);
        for (var i = startChunk; i < totalChunks; i++) {
          if (_cancelledTransferIds.contains(messageId) || !_isRunning) {
            wasCancelled = true;
            break;
          }
          while (_pausedTransferIds.contains(messageId)) {
            if (_cancelledTransferIds.contains(messageId) || !_isRunning) {
              wasCancelled = true;
              break;
            }
            await Future.delayed(const Duration(milliseconds: 250));
          }
          if (wasCancelled) break;

          final offset = i * chunkBytes;
          final remaining = totalLen - offset;
          if (remaining <= 0) break;
          final segmentIndex = offset ~/ MeshPacket.relaySegmentSizeBytes;
          if (selectedSet != null && !selectedSet.contains(segmentIndex)) {
            continue;
          }
          if (lastSegSent >= 0 && lastSegSent != segmentIndex) {
            unawaited(
              _recordSegmentProgress(
                fileName: fileName,
                totalSize: totalLen,
                conversationKey: convKey,
                segmentIndex: lastSegSent,
                sentBytesInSegment: segBytesSent,
                segmentCompleted: true,
              ),
            );
            segBytesSent = 0;
          }
          lastSegSent = segmentIndex;

          final readLen = remaining < chunkBytes ? remaining : chunkBytes;
          await raf.setPosition(offset);
          final slice = await raf.read(readLen);
          String encPayload;
          String encIv;
          if (targetPubKey.isNotEmpty) {
            final enc = await CryptoService.encryptBytesForPeer(
              rawBytes: slice,
              senderPrivateKeyJson: self.privateKeyJson,
              receiverPublicKeyBase64: targetPubKey,
            );
            encPayload = enc.cipherTextBase64;
            encIv = enc.ivBase64;
          } else {
            encPayload = base64Encode(slice);
            encIv = 'plain';
          }
          final chunkPkt = MeshPacket(
            packetId: '$messageId:$i',
            type: isFile ? MeshPacketType.fileChunk : MeshPacketType.videoChunk,
            senderId: self.username,
            senderName: self.displayName,
            senderPublicKey: self.publicKeyBase64,
            receiverId: targetPeerId,
            hopCount: 0,
            maxHops: mediaMaxHops,
            visitedNodes: [self.username],
            encryptedPayload: encPayload,
            iv: encIv,
            senderIp: _localIp,
            senderTcpPort: activeTcpPort,
            senderUdpPort: activeUdpPort,
            ackForPacketId: messageId,
            chunkIndex: i,
            totalChunks: totalChunks,
            segmentIndex: segmentIndex,
            totalSegments: totalSegments,
            groupId: groupId,
            timestamp: timestamp,
          );
          _router.markPacketSeenLocally(chunkPkt.packetId);
          final frameBytes = chunkPkt.toJsonBytes();
          if (!await sendStreamBytes(frameBytes)) {
            _transferProgress.remove(messageId);
            if (lastSegSent >= 0) {
              unawaited(
                _recordSegmentProgress(
                  fileName: fileName,
                  totalSize: totalLen,
                  conversationKey: convKey,
                  segmentIndex: lastSegSent,
                  sentBytesInSegment: segBytesSent,
                  segmentCompleted: false,
                ),
              );
            }
            _appendEvent(
              '${isFile ? "File" : "Video"} stream interrupted at chunk ${i + 1}/$totalChunks',
            );
            notifyListeners();
            return;
          }

          transferredBytes += slice.length;
          segBytesSent += slice.length;
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final dtMs = nowMs - lastSampleMs;
          if (dtMs >= 450) {
            final dBytes = transferredBytes - lastSampleBytes;
            currentSpeed = dBytes > 0 ? (dBytes * 1000.0) / dtMs : 0.0;
            lastSampleMs = nowMs;
            lastSampleBytes = transferredBytes;
          }

          if ((i + 1) % 16 == 0) {
            try {
              await sendCkptFile.writeAsString(
                jsonEncode({'messageId': messageId, 'nextChunk': i + 1}),
                flush: false,
              );
            } catch (_) {}
          }
          _transferProgress[messageId] = (i + 1) / totalChunks;
          _transferDetails[messageId] = TransferProgressInfo(
            transferId: messageId,
            fileName: fileName,
            totalBytes: totalLen,
            transferredBytes: transferredBytes.clamp(0, totalLen),
            speedBytesPerSec: currentSpeed,
            isOutgoing: true,
            isPaused: _pausedTransferIds.contains(messageId),
            selectedSegments: selectedSegments ?? const [],
          );
          if (i % 2 == 0 || i + 1 == totalChunks) {
            notifyListeners();
          }
          await Future.delayed(const Duration(milliseconds: 2));
        }
      } finally {
        await raf?.close();
      }

      if (wasCancelled) {
        if (lastSegSent >= 0) {
          unawaited(
            _recordSegmentProgress(
              fileName: fileName,
              totalSize: totalLen,
              conversationKey: convKey,
              segmentIndex: lastSegSent,
              sentBytesInSegment: segBytesSent,
              segmentCompleted: false,
            ),
          );
        }
        _transferProgress.remove(messageId);
        _appendEvent('${isFile ? "File" : "Video"} "$fileName" cancelled');
        notifyListeners();
        return;
      }

      if (lastSegSent >= 0) {
        await _recordSegmentProgress(
          fileName: fileName,
          totalSize: totalLen,
          conversationKey: convKey,
          segmentIndex: lastSegSent,
          sentBytesInSegment: segBytesSent,
          segmentCompleted: true,
        );
      }

      try {
        if (await sendCkptFile.exists()) await sendCkptFile.delete();
      } catch (_) {}
      _transferProgress.remove(messageId);
      _transferDetails.remove(messageId);
      _scheduleP2pTransferRelease();
      await db.updateMessageDelivery(
        messageId: messageId,
        status: DeliveryStatus.sent,
        hopCount: route?.hopCount ?? 1,
        viaPath: 'Wi-Fi TCP',
      );
      _appendEvent(
        '${isFile ? "File" : "Video"} "$fileName" sent to @$targetPeerId',
      );
      onMessagesUpdated?.call(convKey);
      notifyListeners();
    } catch (e) {
      _transferProgress.remove(messageId);
      _transferDetails.remove(messageId);
      _appendEvent('${isFile ? "File" : "Video"} send error: $e');
      notifyListeners();
    } finally {
      try {
        await directStreamSocket?.close().timeout(const Duration(milliseconds: 400));
      } catch (_) {
        try {
          directStreamSocket?.destroy();
        } catch (_) {}
      }
    }
  }

  Future<void> deleteMessage({
    required String peerUsername,
    required String messageId,
    required bool forEveryone,
  }) async {
    final self = _account;
    if (self == null) return;
    if (forEveryone) {
      final existing = await db.getMessageById(self.username, messageId);
      if (existing != null) {
        await db.updateMessage(
          existing.copyWith(
            content: '🚫 This message was deleted',
            isDeleted: true,
            isPinned: false,
            clearMediaLocalPath: true,
          ),
        );
      }
    } else {
      await db.deleteMessage(
        ownerUsername: self.username,
        peerUsername: peerUsername,
        messageId: messageId,
      );
    }
    _transferProgress.remove(messageId);
    onMessagesUpdated?.call(peerUsername);
    onPeersUpdated?.call();

    if (forEveryone) {
      await _dispatchControlPacketForConversation(
        conversationKey: peerUsername,
        type: MeshPacketType.deleteMsg,
        ackForPacketId: messageId,
      );
      _appendEvent('Sent DELETE_MSG -> $peerUsername');
    }
    notifyListeners();
  }

  Future<void> clearChat(String peerUsername) async {
    final self = _account;
    if (self == null) return;
    await db.clearChatMessages(
      ownerUsername: self.username,
      peerUsername: peerUsername,
    );
    onMessagesUpdated?.call(peerUsername);
    onPeersUpdated?.call();
    notifyListeners();
  }

  Future<void> deleteFriendAndChat(String peerUsername) async {
    final self = _account;
    if (self == null) return;
    _removedFriendIds.add(peerUsername.toLowerCase());
    _lockedWifiPeers.remove(peerUsername.toLowerCase());
    await db.deletePeerAndChat(
      ownerUsername: self.username,
      peerUsername: peerUsername,
    );
    onMessagesUpdated?.call(peerUsername);
    onPeersUpdated?.call();
    notifyListeners();
  }

  MeshPacketType _packetTypeForMessageKind(MessageKind kind) {
    return switch (kind) {
      MessageKind.image => MeshPacketType.image,
      MessageKind.audio => MeshPacketType.voiceNote,
      MessageKind.poll => MeshPacketType.pollCreate,
      MessageKind.video => MeshPacketType.videoStart,
      MessageKind.file => MeshPacketType.fileStart,
      MessageKind.text || MessageKind.location => MeshPacketType.text,
    };
  }

  Future<void> _sendEncrypted({
    required String targetPeerId,
    required MessageKind kind,
    required String displayContent,
    required String rawPayload,
    String? mediaLocalPath,
    String? forcedId,
    int fileSizeBytes = 0,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
    String? metadataJson,
  }) async {
    final self = _account;
    if (self == null) return;
    final id = forcedId ?? const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final peer = await db.getPeer(self.username, targetPeerId);
    var route = _router.getRoute(targetPeerId);
    final discPeer = _discoveredPeers[targetPeerId.trim().toLowerCase()];
    var targetPubKey = (route?.publicKeyBase64.isNotEmpty == true)
        ? route!.publicKeyBase64
        : (peer?.publicKeyBase64.isNotEmpty == true
            ? peer!.publicKeyBase64
            : (discPeer?.publicKeyBase64 ?? ''));
    var directTarget = _resolvePeerDirectTarget(targetPeerId, peerHint: peer);
    final wifiIp =
        directTarget?.ip ?? _resolveLockedWifiIp(targetPeerId) ?? peer?.effectiveWifiIp;
    final bleId =
        peer?.effectiveBleDeviceId ?? _bleService.deviceIdForUsername(targetPeerId);

    final msg = ChatMessage(
      id: id,
      ownerUsername: self.username,
      peerUsername: targetPeerId,
      senderId: self.username,
      receiverId: targetPeerId,
      content: displayContent,
      kind: kind,
      mediaLocalPath: mediaLocalPath,
      timestamp: now,
      isOutgoing: true,
      status: DeliveryStatus.pending,
      hopCount: route?.hopCount ?? 1,
      viaPath: route?.viaNodeName ?? '',
      fileSizeBytes: fileSizeBytes,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
      metadataJson: metadataJson,
    );
    await db.insertMessage(msg);
    _peersWithPendingOutbox.add(targetPeerId.trim().toLowerCase());
    await db.upsertPeer(
      PeerContact(
        ownerUsername: self.username,
        username: targetPeerId,
        displayName: peer?.displayName ?? route?.displayName ?? targetPeerId,
        publicKeyBase64: targetPubKey,
        signingPublicKeyBase64: peer?.signingPublicKeyBase64 ?? '',
        avatarBase64: peer?.avatarBase64 ?? route?.avatarBase64 ?? '',
        isFriend: true,
        isBlocked: peer?.isBlocked ?? false,
        reachability: peer?.reachability ?? PeerReachability.offline,
        hopCount: route?.hopCount ?? 0,
        viaPeerName: route?.viaNodeName,
        wifiIp: wifiIp,
        bleDeviceId: bleId,
        lastIpAddress: wifiIp,
        deviceAddress: peer?.deviceAddress,
        tcpPort: directTarget?.tcpPort ?? peer?.tcpPort ?? meshTcpPort,
        udpPort: directTarget?.udpPort ?? peer?.udpPort ?? meshUdpPort,
        lastMessagePreview: _previewForKind(kind, displayContent),
        lastSeenMs: (peer?.isActiveOnline == true) ? now : (peer?.lastSeenMs ?? 0),
        isMuted: peer?.isMuted ?? false,
      ),
    );
    onMessagesUpdated?.call(targetPeerId);
    onPeersUpdated?.call();

    // Ensure a live TCP link exists to locked Wi-Fi IP or discover a multi-hop route
    var links = _router
        .resolveOutboundLinks(targetPeerId: targetPeerId)
        .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
        .toList();

    if ((links.isEmpty || targetPubKey.isEmpty) &&
        wifiIp != null &&
        _isValidIpv4(wifiIp)) {
      await _connectTcpAndWaitRoute(
        wifiIp,
        targetPeerId,
        port: directTarget?.tcpPort ?? meshTcpPort,
      );
      route = _router.getRoute(targetPeerId);
      if (targetPubKey.isEmpty) {
        targetPubKey = route?.publicKeyBase64 ?? '';
      }
      links = _router
          .resolveOutboundLinks(targetPeerId: targetPeerId)
          .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
          .toList();
    }

    if (links.isEmpty && wifiIp == null) {
      if (_activeSockets.isNotEmpty || _bleService.hasOpenBleOnlyLink) {
        final discovered = await discoverRouteToPeer(
          targetPeerId,
          timeout: const Duration(milliseconds: 1400),
        );
        if (discovered) {
          route = _router.getRoute(targetPeerId);
          if (targetPubKey.isEmpty) {
            targetPubKey = route?.publicKeyBase64 ?? '';
          }
          links = _router
              .resolveOutboundLinks(targetPeerId: targetPeerId)
              .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
              .toList();
        }
      }
      if (links.isEmpty && Platform.isAndroid && !(await _hasExistingWifiNetwork())) {
        _hasPendingDirectTransferRequest = true;
        unawaited(
          _evaluateDynamicGroupOwnerElection(
            force: true,
            allowWhenNoWifiTransfer: true,
          ),
        );
      }
    }

    directTarget = _resolvePeerDirectTarget(targetPeerId, peerHint: peer);
    final resolvedTargetIp = directTarget?.ip ?? wifiIp;
    final hasDirectWifiTarget =
        links.isNotEmpty || (resolvedTargetIp != null && _isValidIpv4(resolvedTargetIp));
    final pktType = _packetTypeForMessageKind(kind);

    if (hasDirectWifiTarget) {
      final ok = await _transmitPacket(
        self: self,
        targetPeerId: targetPeerId,
        targetPubKey: targetPubKey,
        messageId: id,
        type: pktType,
        rawPayload: rawPayload,
        timestamp: now,
        links: links,
        viaPath: route?.viaNodeName ?? '',
        hopCount: route?.hopCount ?? 1,
        messageKind: kind.name,
        fileSizeBytes: fileSizeBytes,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
        metadataJson: metadataJson,
        peerHint: peer,
        fallbackIp: resolvedTargetIp,
      );
      if (ok) {
        _emitWakeupPulseForFlag(
          (kind == MessageKind.image || kind == MessageKind.audio)
              ? wakeFlagMedia
              : wakeFlagChat,
        );
        return;
      }
    }

    // Force Full-Speed Wi-Fi when app is in foreground and any Wi-Fi route/socket exists.
    final hasWifiRoute =
        (wifiIp != null && _isValidIpv4(wifiIp)) || _hasWifiRouteForPeer(targetPeerId);
    final skipBleWhenForeground =
        _isAppForeground && (hasWifiRoute || hasDirectWifiTarget || _activeSockets.isNotEmpty);
    if (!skipBleWhenForeground &&
        !hasWifiRoute &&
        bleId != null &&
        (kind == MessageKind.text ||
            kind == MessageKind.location ||
            kind == MessageKind.poll)) {
      var payloadBody = rawPayload;
      var iv = '';
      var isEnc = false;
      if (targetPubKey.isNotEmpty) {
        try {
          final enc = await CryptoService.encryptForPeer(
            plaintext: rawPayload,
            senderPrivateKeyJson: self.privateKeyJson,
            receiverPublicKeyBase64: targetPubKey,
          );
          payloadBody = enc.cipherTextBase64;
          iv = enc.ivBase64;
          isEnc = true;
        } catch (_) {}
      }

      if (kind == MessageKind.text &&
          replyToId == null &&
          metadataJson == null) {
        final sent = await _bleService.sendJsonFrame(bleId, {
          't': 'msg',
          'id': id,
          'u': self.username,
          'n': self.displayName,
          'k': self.publicKeyBase64,
          'b': payloadBody,
          'iv': iv,
          'enc': isEnc,
          'ts': now,
        });
        if (sent) {
          await db.updateMessageDelivery(
            messageId: id,
            status: DeliveryStatus.sent,
            hopCount: 1,
            viaPath: 'BLE GATT',
          );
          onMessagesUpdated?.call(targetPeerId);
          _appendEvent('BLE Message sent to @$targetPeerId');
          _emitWakeupPulseForFlag(wakeFlagChat);
          notifyListeners();
          return;
        }
      }
    }

    // Multi-hop BLE Bridge Fallback (only if not foreground-Wi-Fi) or Store-Carry-Forward 24h Outbox
    if (targetPubKey.isNotEmpty) {
      final encrypted = await CryptoService.encryptForPeer(
        plaintext: rawPayload,
        senderPrivateKeyJson: self.privateKeyJson,
        receiverPublicKeyBase64: targetPubKey,
      );
      final packet = await _signPacket(
        self,
        MeshPacket(
          packetId: id,
          type: pktType,
          senderId: self.username,
          senderName: self.displayName,
          senderPublicKey: self.publicKeyBase64,
          senderAvatarBase64: self.avatarBase64,
          receiverId: targetPeerId,
          hopCount: 0,
          maxHops: _effectiveOutgoingMaxHops,
          visitedNodes: [self.username],
          pathTrace: [self.username.toLowerCase()],
          encryptedPayload: encrypted.cipherTextBase64,
          iv: encrypted.ivBase64,
          senderIp: _localIp,
          senderTcpPort: activeTcpPort,
          senderUdpPort: activeUdpPort,
          fileSizeBytes: fileSizeBytes,
          messageKind: kind.name,
          replyToId: replyToId,
          replyToSender: replyToSender,
          replyToPreview: replyToPreview,
          metadataJson: metadataJson,
          timestamp: now,
        ),
      );
      if (!skipBleWhenForeground &&
          _bleService.hasOpenBleOnlyLink &&
          (kind == MessageKind.text ||
              kind == MessageKind.location ||
              kind == MessageKind.poll)) {
        _router.markPacketSeenLocally(packet.packetId);
        await _bleService.broadcastRawFrameToBleOnlyPeers({
          't': 'mesh_pkt',
          'pkt': packet.toJson(),
        });
        await db.updateMessageDelivery(
          messageId: id,
          status: DeliveryStatus.sent,
          hopCount: route?.hopCount ?? 2,
          viaPath: 'BLE Bridge',
        );
        onMessagesUpdated?.call(targetPeerId);
        return;
      }
      await _enqueuePendingRelayPacket(
        packet,
        targetPeerId: targetPeerId,
        mediaLocalPath: mediaLocalPath,
      );
      _appendEvent('Queued in 24h Store-Carry-Forward outbox for @$targetPeerId');
    }
  }

  Future<bool> _transmitPacket({
    required LocalAccount self,
    required String targetPeerId,
    required String targetPubKey,
    required String messageId,
    required MeshPacketType type,
    required String rawPayload,
    required int timestamp,
    required List<String> links,
    required String viaPath,
    required int hopCount,
    String messageKind = '',
    int fileSizeBytes = 0,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
    String? metadataJson,
    PeerContact? peerHint,
    String? fallbackIp,
  }) async {
    String cipherText;
    String iv;
    if (targetPubKey.isNotEmpty) {
      final encrypted = await CryptoService.encryptForPeer(
        plaintext: rawPayload,
        senderPrivateKeyJson: self.privateKeyJson,
        receiverPublicKeyBase64: targetPubKey,
      );
      cipherText = encrypted.cipherTextBase64;
      iv = encrypted.ivBase64;
    } else {
      cipherText = base64Encode(utf8.encode(rawPayload));
      iv = 'plain';
    }
    final packet = await _signPacket(
      self,
      MeshPacket(
        packetId: messageId,
        type: type,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        senderAvatarBase64: self.avatarBase64,
        receiverId: targetPeerId,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        pathTrace: [self.username.toLowerCase()],
        encryptedPayload: cipherText,
        iv: iv,
        senderIp: _localIp,
        senderTcpPort: activeTcpPort,
        senderUdpPort: activeUdpPort,
        fileSizeBytes: fileSizeBytes,
        messageKind: messageKind,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
        metadataJson: metadataJson,
        timestamp: timestamp,
      ),
    );
    _router.markPacketSeenLocally(packet.packetId);
    final bytes = packet.toJsonBytes();
    var anySent = false;
    for (final link in links) {
      if (_sendFrame(link, bytes)) {
        anySent = true;
      }
    }
    final directSent = await _sendPacketToDirectTarget(
      targetPeerId,
      packet,
      peerHint: peerHint,
      fallbackIp: fallbackIp,
    );
    anySent = anySent || directSent;
    if (anySent) {
      final routeSummary =
          routeViaSummaryForPeer(targetPeerId) ??
          (viaPath.isNotEmpty ? viaPath : 'Wi-Fi Direct');
      if (links.isNotEmpty) {
        _scheduleMultiHopAckWatch(packet, links.first);
      }
      await db.updateMessageDelivery(
        messageId: messageId,
        status: DeliveryStatus.sent,
        hopCount: hopCount,
        viaPath: routeSummary,
      );
      onMessagesUpdated?.call(targetPeerId);
    }
    return anySent;
  }

  Future<void> _flushPendingOutbox({String? onlyPeerId}) async {
    final self = _account;
    if (self == null || !_isRunning || _pauseDataMuleForVoiceCall) return;
    if (_isFlushingOutbox) {
      _outboxFlushQueued = true;
      return;
    }
    _isFlushingOutbox = true;
    try {
      final normOnly = onlyPeerId?.trim().toLowerCase();
      final dbPendingPeers = await db.getAllPendingPeerUsernames(self.username);
      _peersWithPendingOutbox
        ..clear()
        ..addAll(dbPendingPeers);

      final targets = <String>{
        if (normOnly != null && normOnly.isNotEmpty)
          normOnly
        else ...{
          ...dbPendingPeers,
          ..._router.allRoutes.map((r) => r.peerId.trim().toLowerCase()),
          ..._lockedWifiPeers.keys,
        },
      }..remove('');

      for (final targetId in targets) {
        final pending =
            await db.getPendingMessagesForPeer(self.username, targetId);
        if (pending.isEmpty) {
          _peersWithPendingOutbox.remove(targetId);
          continue;
        }

        final peer = await db.getPeer(self.username, targetId);
        var route = _router.getRoute(targetId);
        final discPeer = _discoveredPeers[targetId.trim().toLowerCase()];
        var pubKey = (route?.publicKeyBase64.isNotEmpty == true)
            ? route!.publicKeyBase64
            : (peer?.publicKeyBase64.isNotEmpty == true
                ? peer!.publicKeyBase64
                : (discPeer?.publicKeyBase64 ?? ''));
        var links = _router
            .resolveOutboundLinks(targetPeerId: targetId)
            .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
            .toList();

        final directTarget = _resolvePeerDirectTarget(targetId, peerHint: peer);
        final lockedIp =
            directTarget?.ip ?? _resolveLockedWifiIp(targetId) ?? peer?.effectiveWifiIp;
        if ((links.isEmpty || pubKey.isEmpty) &&
            lockedIp != null &&
            _isValidIpv4(lockedIp)) {
          await _connectTcpAndWaitRoute(
            lockedIp,
            targetId,
            port: directTarget?.tcpPort ?? meshTcpPort,
          );
          route = _router.getRoute(targetId);
          if (pubKey.isEmpty) {
            pubKey = route?.publicKeyBase64 ?? '';
          }
          links = _router
              .resolveOutboundLinks(targetPeerId: targetId)
              .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
              .toList();
        }
        if (links.isEmpty &&
            directTarget == null &&
            (lockedIp == null || !_isValidIpv4(lockedIp))) {
          continue;
        }

        for (final msg in pending) {
          if (_transferProgress.containsKey(msg.id)) continue;
          if ((msg.kind == MessageKind.video || msg.kind == MessageKind.file) &&
              msg.mediaLocalPath != null) {
            final file = File(msg.mediaLocalPath!);
            if (!await file.exists()) continue;
            final size = await file.length();
            var thumbB64 = '';
            if (msg.kind == MessageKind.video) {
              final thumbBytes =
                  await PlatformBridge.getVideoThumbnail(msg.mediaLocalPath!);
              if (thumbBytes != null) thumbB64 = base64Encode(thumbBytes);
            }
            await _streamVideoOverTcp(
              self: self,
              targetPeerId: targetId,
              messageId: msg.id,
              localPath: msg.mediaLocalPath!,
              fileName: msg.content,
              fileSizeBytes: size,
              thumbnailBase64: thumbB64,
              timestamp: msg.timestamp,
              isFile: msg.kind == MessageKind.file,
              replyToId: msg.replyToId,
              replyToSender: msg.replyToSender,
              replyToPreview: msg.replyToPreview,
            );
            continue;
          }
          var payload = msg.content;
          if ((msg.kind == MessageKind.image || msg.kind == MessageKind.audio) &&
              msg.mediaLocalPath != null) {
            final file = File(msg.mediaLocalPath!);
            if (!await file.exists()) continue;
            payload = base64Encode(await file.readAsBytes());
          }
          await _transmitPacket(
            self: self,
            targetPeerId: targetId,
            targetPubKey: pubKey,
            messageId: msg.id,
            type: _packetTypeForMessageKind(msg.kind),
            rawPayload: payload,
            timestamp: msg.timestamp,
            links: links,
            viaPath: route?.viaNodeName ?? '',
            hopCount: route?.hopCount ?? 1,
            messageKind: msg.kind.name,
            fileSizeBytes: msg.fileSizeBytes,
            replyToId: msg.replyToId,
            replyToSender: msg.replyToSender,
            replyToPreview: msg.replyToPreview,
            metadataJson: msg.metadataJson,
            peerHint: peer,
            fallbackIp: lockedIp,
          );
        }
      }
    } finally {
      _isFlushingOutbox = false;
      if (_outboxFlushQueued) {
        _outboxFlushQueued = false;
        unawaited(_flushPendingOutbox());
      }
    }
  }

  // -------------------------------------------------------------------------
  // Group Chat Sync & Store-Carry-Forward 24-Hour Outbox
  // -------------------------------------------------------------------------

  Future<void> sendGroupCreate(MeshGroup group) async {
    final self = _account;
    if (self == null) return;
    final cleanMembers = MeshGroup.sanitizeMembers(group.members);
    final pkt = await _signPacket(
      self,
      MeshPacket(
        packetId: 'grp_${group.groupId}_${DateTime.now().millisecondsSinceEpoch}',
        type: MeshPacketType.groupCreate,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        senderAvatarBase64: self.avatarBase64,
        receiverId: 'ALL',
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        pathTrace: [self.username.toLowerCase()],
        groupId: group.groupId,
        groupName: group.groupName,
        groupMembers: cleanMembers,
        metadataJson: jsonEncode({'adminPeerId': group.effectiveAdminPeerId}),
        senderIp: _localIp,
        senderTcpPort: meshTcpPort,
        senderUdpPort: meshUdpPort,
        timestamp: group.lastActivityMs,
      ),
    );
    _router.markPacketSeenLocally(pkt.packetId);
    final tcpBytes = pkt.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, tcpBytes);
    }
    for (final member in cleanMembers) {
      if (member == self.username.toLowerCase()) continue;
      unawaited(_sendPacketToDirectTarget(member, pkt));
    }
    unawaited(
      _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': pkt.toJson(),
      }),
    );

    for (final member in cleanMembers) {
      if (member == self.username.toLowerCase()) continue;
      final online = _router.getRoute(member) != null ||
          _hasWifiRouteForPeer(member) ||
          _bleService.deviceIdForUsername(member) != null;
      if (!online) {
        await _enqueuePendingRelayPacket(pkt, targetPeerId: member);
      }
    }
  }

  Future<void> sendGroupDelete(MeshGroup group) async {
    final self = _account;
    if (self == null) return;
    final adminId = group.effectiveAdminPeerId;
    if (self.username.trim().toLowerCase() != adminId) return;
    final cleanMembers = MeshGroup.sanitizeMembers(group.members);
    final pkt = await _signPacket(
      self,
      MeshPacket(
        packetId: 'grpdel_${group.groupId}_${DateTime.now().millisecondsSinceEpoch}',
        type: MeshPacketType.groupDelete,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        receiverId: 'ALL',
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        pathTrace: [self.username.toLowerCase()],
        groupId: group.groupId,
        groupName: group.groupName,
        groupMembers: cleanMembers,
        metadataJson: jsonEncode({
          'groupId': group.groupId,
          'adminPeerId': adminId,
        }),
        senderIp: _localIp,
        senderTcpPort: meshTcpPort,
        senderUdpPort: meshUdpPort,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    _router.markPacketSeenLocally(pkt.packetId);
    final tcpBytes = pkt.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, tcpBytes);
    }
    for (final member in cleanMembers) {
      if (member == self.username.toLowerCase()) continue;
      unawaited(_sendPacketToDirectTarget(member, pkt));
    }
    unawaited(
      _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': pkt.toJson(),
      }),
    );
    _appendEvent('Broadcast GROUP_DELETE for "${group.groupName}"');
  }

  Future<void> startGroupVoiceCall(MeshGroup group) async {
    final self = _account;
    if (self == null) return;
    final hasMic = await voiceCallEngine.ensureMicrophonePermission();
    if (!hasMic) {
      _appendEvent('Group voice call blocked: microphone permission denied');
      return;
    }
    final localVoicePort = await voiceCallEngine.ensureSocketBound();
    final callId = const Uuid().v4();
    final selfLower = self.username.trim().toLowerCase();
    final members = MeshGroup.sanitizeMembers(group.members)
        .where((m) => m != selfLower)
        .toList();

    final endpoints = <({String ip, int port})>[];
    var skippedBeyondTwoHops = false;
    for (final member in members) {
      final route = _router.getRoute(member);
      if (route != null && route.hopCount > maxGroupCallHops) {
        skippedBeyondTwoHops = true;
        continue;
      }
      final target = _resolvePeerDirectTarget(member);
      final ip = target?.ip ?? _resolveLockedWifiIp(member);
      if (ip != null && _isValidIpv4(ip)) {
        endpoints.add((ip: ip, port: VoiceCallEngine.defaultVoiceUdpPort));
      } else {
        skippedBeyondTwoHops = true;
      }
    }

    final statusNote = skippedBeyondTwoHops
        ? 'Group call active • Group call limited to $maxGroupCallHops hops'
        : 'Group call active (${endpoints.length} ready • max $maxGroupCallHops hops)';

    voiceCallEngine.setGroupCallActive(
      callId: callId,
      groupId: group.groupId,
      groupName: group.groupName,
      endpoints: endpoints,
      statusNote: statusNote,
    );
    notifyListeners();

    final signalPayload = <String, dynamic>{
      'type': 'GROUP_CALL_INVITE',
      'callId': callId,
      'groupId': group.groupId,
      'groupName': group.groupName,
      'senderId': self.username,
      'senderName': self.displayName,
      'voiceUdpPort': localVoicePort,
      'tcpPort': activeTcpPort,
      'udpPort': activeUdpPort,
      'hopCount': 0,
      'maxHops': maxGroupCallHops,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    for (final member in members) {
      final route = _router.getRoute(member);
      if (route != null && route.hopCount > maxGroupCallHops) continue;
      final target = _resolvePeerDirectTarget(member);
      final ip = target?.ip ?? _resolveLockedWifiIp(member);
      if (ip != null && _isValidIpv4(ip)) {
        unawaited(
          _sendUdpSignal(
            ip,
            signalPayload,
            port: target?.udpPort ?? meshUdpPort,
          ),
        );
      }
    }
    _appendEvent(
      'Started group voice call "${group.groupName}" (${endpoints.length} Wi-Fi targets, max $maxGroupCallHops hops)',
    );
  }

  Future<void> sendGroupTextMessage(
    MeshGroup group,
    String plaintext, {
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    await _sendGroupEncrypted(
      group: group,
      kind: MessageKind.text,
      displayContent: plaintext,
      rawPayload: plaintext,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
    );
  }

  Future<void> sendGroupImageMessage(
    MeshGroup group,
    String sourcePath, {
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final msgId = const Uuid().v4();
    final compressed = await ImageCompressionService.compressAndSave(
      sourcePath: sourcePath,
      messageId: msgId,
    );
    if (compressed == null) return;
    await _sendGroupEncrypted(
      group: group,
      kind: MessageKind.image,
      displayContent: 'Photo',
      rawPayload: base64Encode(compressed.jpegBytes),
      mediaLocalPath: compressed.localPath,
      forcedId: msgId,
      fileSizeBytes: compressed.jpegBytes.length,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
    );
  }

  Future<void> sendGroupVoiceNoteMessage(
    MeshGroup group, {
    required String localPath,
    required int durationMs,
    int fileSizeBytes = 0,
    List<int>? waveform,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final file = File(localPath);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return;
    final msgId = const Uuid().v4();
    final meta = jsonEncode({
      'durationMs': durationMs,
      if (waveform != null) 'waveform': waveform,
    });
    await _sendGroupEncrypted(
      group: group,
      kind: MessageKind.audio,
      displayContent: 'Voice message',
      rawPayload: base64Encode(bytes),
      mediaLocalPath: localPath,
      forcedId: msgId,
      fileSizeBytes: fileSizeBytes > 0 ? fileSizeBytes : bytes.length,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
      metadataJson: meta,
    );
  }

  Future<void> sendGroupLocationMessage(
    MeshGroup group, {
    required double lat,
    required double lng,
    double accuracy = 0.0,
    String label = '',
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final coords = '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
    final meta = jsonEncode({
      'lat': lat,
      'lng': lng,
      'accuracy': accuracy,
      'label': label,
    });
    await _sendGroupEncrypted(
      group: group,
      kind: MessageKind.location,
      displayContent: label.isNotEmpty ? '$label ($coords)' : coords,
      rawPayload: coords,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
      metadataJson: meta,
    );
  }

  Future<void> sendGroupPollMessage(
    MeshGroup group, {
    required String question,
    required List<String> options,
    bool allowMultiple = false,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final msgId = const Uuid().v4();
    final meta = jsonEncode({
      'question': question,
      'options': options,
      'allowMultiple': allowMultiple,
      'votes': <String, List<int>>{},
    });
    await _sendGroupEncrypted(
      group: group,
      kind: MessageKind.poll,
      displayContent: question,
      rawPayload: question,
      forcedId: msgId,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
      metadataJson: meta,
    );
  }

  Future<String?> sendGroupVideoMessage(
    MeshGroup group,
    String sourcePath, {
    List<int>? selectedSegments,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final self = _account;
    if (self == null) return 'Not signed in';
    final srcFile = File(sourcePath);
    if (!await srcFile.exists()) return 'Selected video file was not found';
    final sizeBytes = await srcFile.length();
    if (sizeBytes <= 0) return 'Selected video is empty';
    if (sizeBytes > MeshPacket.maxFileSizeBytes) {
      return 'Video exceeds 500 MB offline Wi-Fi limit';
    }

    final msgId = const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final fileName = p.basename(sourcePath);
    final localPath = await ImageCompressionService.copyVideoToChatMedia(
      sourcePath: sourcePath,
      messageId: msgId,
    );

    var thumbBase64 = '';
    final thumbBytes = await PlatformBridge.getVideoThumbnail(localPath);
    if (thumbBytes != null && thumbBytes.isNotEmpty) {
      await ImageCompressionService.saveVideoThumbnailBytes(
        videoPath: localPath,
        jpegBytes: thumbBytes,
      );
      thumbBase64 = base64Encode(thumbBytes);
    }

    await db.insertMessage(
      ChatMessage(
        id: msgId,
        ownerUsername: self.username,
        peerUsername: group.peerKey,
        senderId: self.username,
        receiverId: group.groupId,
        content: fileName,
        kind: MessageKind.video,
        mediaLocalPath: localPath,
        timestamp: now,
        isOutgoing: true,
        status: DeliveryStatus.pending,
        hopCount: 1,
        viaPath: 'Group Wi-Fi TCP',
        fileSizeBytes: sizeBytes,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
      ),
    );
    await db.upsertGroup(
      group.copyWith(
        lastMessagePreview: 'You: 🎥 Video ($fileName)',
        lastActivityMs: now,
      ),
    );
    onMessagesUpdated?.call(group.peerKey);
    onGroupsUpdated?.call();

    for (final member in group.members) {
      if (member == self.username) continue;
      unawaited(
        _streamVideoOverTcp(
          self: self,
          targetPeerId: member,
          messageId: msgId,
          localPath: localPath,
          fileName: fileName,
          fileSizeBytes: sizeBytes,
          thumbnailBase64: thumbBase64,
          timestamp: now,
          groupId: group.groupId,
          groupName: group.groupName,
          selectedSegments: selectedSegments,
          replyToId: replyToId,
          replyToSender: replyToSender,
          replyToPreview: replyToPreview,
        ),
      );
    }
    return null;
  }

  Future<String?> sendGroupFileMessage(
    MeshGroup group,
    String sourcePath, {
    List<int>? selectedSegments,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
  }) async {
    final self = _account;
    if (self == null) return 'Not signed in';
    final srcFile = File(sourcePath);
    if (!await srcFile.exists()) return 'Selected file was not found';
    final sizeBytes = await srcFile.length();
    if (sizeBytes <= 0) return 'Selected file is empty';
    if (sizeBytes > MeshPacket.maxFileSizeBytes) {
      return 'File exceeds 500 MB offline Wi-Fi limit';
    }

    final msgId = const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final fileName = p.basename(sourcePath);
    final localPath = await ImageCompressionService.copyFileToChatMedia(
      sourcePath: sourcePath,
      messageId: msgId,
      preferredFileName: fileName,
    );

    await db.insertMessage(
      ChatMessage(
        id: msgId,
        ownerUsername: self.username,
        peerUsername: group.peerKey,
        senderId: self.username,
        receiverId: group.groupId,
        content: fileName,
        kind: MessageKind.file,
        mediaLocalPath: localPath,
        timestamp: now,
        isOutgoing: true,
        status: DeliveryStatus.pending,
        hopCount: 1,
        viaPath: 'Group Wi-Fi TCP',
        fileSizeBytes: sizeBytes,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
      ),
    );
    await db.upsertGroup(
      group.copyWith(
        lastMessagePreview: 'You: 📎 $fileName',
        lastActivityMs: now,
      ),
    );
    onMessagesUpdated?.call(group.peerKey);
    onGroupsUpdated?.call();

    for (final member in group.members) {
      if (member == self.username) continue;
      unawaited(
        _streamVideoOverTcp(
          self: self,
          targetPeerId: member,
          messageId: msgId,
          localPath: localPath,
          fileName: fileName,
          fileSizeBytes: sizeBytes,
          thumbnailBase64: '',
          timestamp: now,
          groupId: group.groupId,
          groupName: group.groupName,
          isFile: true,
          selectedSegments: selectedSegments,
          replyToId: replyToId,
          replyToSender: replyToSender,
          replyToPreview: replyToPreview,
        ),
      );
    }
    return null;
  }

  Future<void> _sendGroupEncrypted({
    required MeshGroup group,
    required MessageKind kind,
    required String displayContent,
    required String rawPayload,
    String? mediaLocalPath,
    String? forcedId,
    int fileSizeBytes = 0,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
    String? metadataJson,
  }) async {
    final self = _account;
    if (self == null) return;
    final id = forcedId ?? const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;

    await db.insertMessage(
      ChatMessage(
        id: id,
        ownerUsername: self.username,
        peerUsername: group.peerKey,
        senderId: self.username,
        receiverId: group.groupId,
        content: displayContent,
        kind: kind,
        mediaLocalPath: mediaLocalPath,
        timestamp: now,
        isOutgoing: true,
        status: DeliveryStatus.pending,
        hopCount: 1,
        viaPath: 'Group Mesh',
        fileSizeBytes: fileSizeBytes,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
        metadataJson: metadataJson,
      ),
    );
    await db.upsertGroup(
      group.copyWith(
        lastMessagePreview: 'You: ${_previewForKind(kind, displayContent)}',
        lastActivityMs: now,
      ),
    );
    onMessagesUpdated?.call(group.peerKey);
    onGroupsUpdated?.call();

    final envelopes = <String, Map<String, String>>{};
    for (final member in group.members) {
      final norm = member.trim().toLowerCase();
      if (norm.isEmpty || norm == self.username.toLowerCase()) continue;
      final peer = await db.getPeer(self.username, norm);
      final route = _router.getRoute(norm);
      final pubKey = (route?.publicKeyBase64.isNotEmpty == true)
          ? route!.publicKeyBase64
          : (peer?.publicKeyBase64 ?? '');
      if (pubKey.isNotEmpty) {
        try {
          final enc = await CryptoService.encryptForPeer(
            plaintext: rawPayload,
            senderPrivateKeyJson: self.privateKeyJson,
            receiverPublicKeyBase64: pubKey,
          );
          envelopes[norm] = {'c': enc.cipherTextBase64, 'iv': enc.ivBase64};
          continue;
        } catch (_) {}
      }
      envelopes[norm] = {
        'c': base64Encode(utf8.encode(rawPayload)),
        'iv': '',
        'alg': 'b64',
      };
    }

    final pkt = await _signPacket(
      self,
      MeshPacket(
        packetId: id,
        type: MeshPacketType.groupMsg,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        senderAvatarBase64: self.avatarBase64,
        receiverId: group.groupId,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        pathTrace: [self.username.toLowerCase()],
        groupId: group.groupId,
        groupName: group.groupName,
        groupMembers: group.members,
        messageKind: kind.name,
        memberEnvelopes: envelopes,
        fileSizeBytes: fileSizeBytes,
        replyToId: replyToId,
        replyToSender: replyToSender,
        replyToPreview: replyToPreview,
        metadataJson: metadataJson,
        senderIp: _localIp,
        senderTcpPort: meshTcpPort,
        senderUdpPort: meshUdpPort,
        timestamp: now,
      ),
    );
    _router.markPacketSeenLocally(pkt.packetId);

    var anyDispatched = false;
    final tcpBytes = pkt.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      if (_sendFrame(linkId, tcpBytes)) anyDispatched = true;
    }
    final directFutures = <Future<bool>>[];
    for (final member in group.members) {
      final norm = member.trim().toLowerCase();
      if (norm.isEmpty || norm == self.username.toLowerCase()) continue;
      directFutures.add(_sendPacketToDirectTarget(norm, pkt));
    }
    if (directFutures.isNotEmpty) {
      final results = await Future.wait<bool>(directFutures);
      if (results.any((ok) => ok)) anyDispatched = true;
    }
    if (_bleService.hasOpenBleOnlyLink ||
        _bleService.activeBleOnlyDeviceIds.isNotEmpty) {
      await _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': pkt.toJson(),
      });
      anyDispatched = true;
    }

    if (anyDispatched) {
      _emitWakeupPulseForFlag(
        (kind == MessageKind.image || kind == MessageKind.audio)
            ? wakeFlagMedia
            : wakeFlagChat,
      );
      await db.updateMessageDelivery(
        messageId: id,
        status: DeliveryStatus.sent,
        hopCount: 1,
        viaPath: 'Group Mesh',
      );
      onMessagesUpdated?.call(group.peerKey);
    }

    for (final member in group.members) {
      final norm = member.trim().toLowerCase();
      if (norm.isEmpty || norm == self.username.toLowerCase()) continue;
      final online = _router.getRoute(norm) != null ||
          _hasWifiRouteForPeer(norm) ||
          _bleService.deviceIdForUsername(norm) != null;
      if (!online) {
        await _enqueuePendingRelayPacket(
          pkt,
          targetPeerId: norm,
          mediaLocalPath: mediaLocalPath,
        );
      }
    }
  }

  // -------------------------------------------------------------------------
  // Social Signals: Typing, Read Receipts, Reactions, Edits, Pins, Polls, Stories
  // -------------------------------------------------------------------------

  Future<void> _dispatchControlPacketForConversation({
    required String conversationKey,
    required MeshPacketType type,
    String ackForPacketId = '',
    String? metadataJson,
    String encryptedPayload = '',
    bool allowRelayQueue = true,
  }) async {
    final self = _account;
    if (self == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final isGroup = conversationKey.startsWith('group:');
    final groupId = isGroup ? conversationKey.substring(6) : '';

    if (isGroup) {
      final group = await db.getGroup(self.username, groupId);
      final members = group?.members ?? const <String>[];
      for (final member in members) {
        final norm = member.trim().toLowerCase();
        if (norm.isEmpty || norm == self.username.toLowerCase()) continue;
        final pkt = await _signPacket(
          self,
          MeshPacket(
            type: type,
            senderId: self.username,
            senderName: self.displayName,
            senderPublicKey: self.publicKeyBase64,
            receiverId: norm,
            hopCount: 0,
            maxHops: _effectiveOutgoingMaxHops,
            visitedNodes: [self.username],
            pathTrace: [self.username.toLowerCase()],
            groupId: groupId,
            ackForPacketId: ackForPacketId,
            encryptedPayload: encryptedPayload,
            metadataJson: metadataJson,
            senderIp: _localIp,
            senderTcpPort: meshTcpPort,
            senderUdpPort: meshUdpPort,
            timestamp: now,
          ),
        );
        _router.markPacketSeenLocally(pkt.packetId);
        final bytes = pkt.toJsonBytes();
        var sent = false;
        for (final link in _router.resolveOutboundLinks(targetPeerId: norm)) {
          if (_sendFrame(link, bytes)) sent = true;
        }
        if (await _sendPacketToDirectTarget(norm, pkt)) {
          sent = true;
        }
        if (!sent && _bleService.deviceIdForUsername(norm) != null) {
          sent = await _bleService.sendJsonFrameToPeer(
            norm,
            {'t': 'mesh_pkt', 'pkt': pkt.toJson()},
            bypassWifiCheck: true,
          );
        }
        if (!sent && allowRelayQueue) {
          await _enqueuePendingRelayPacket(pkt, targetPeerId: norm);
        }
      }
      return;
    }

    final targetPeer = conversationKey.trim().toLowerCase();
    if (targetPeer.isEmpty || targetPeer == self.username.toLowerCase()) return;
    final pkt = await _signPacket(
      self,
      MeshPacket(
        type: type,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        receiverId: targetPeer,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        pathTrace: [self.username.toLowerCase()],
        ackForPacketId: ackForPacketId,
        encryptedPayload: encryptedPayload,
        metadataJson: metadataJson,
        senderIp: _localIp,
        senderTcpPort: meshTcpPort,
        senderUdpPort: meshUdpPort,
        timestamp: now,
      ),
    );
    _router.markPacketSeenLocally(pkt.packetId);
    final bytes = pkt.toJsonBytes();
    var sent = false;
    for (final link in _router.resolveOutboundLinks(targetPeerId: targetPeer)) {
      if (_sendFrame(link, bytes)) sent = true;
    }
    if (await _sendPacketToDirectTarget(targetPeer, pkt)) {
      sent = true;
    }
    if (!sent && _bleService.hasOpenBleOnlyLink) {
      await _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': pkt.toJson(),
      });
      sent = true;
    }
    if (!sent && type != MeshPacketType.typing) {
      unawaited(discoverRouteToPeer(targetPeer));
    }
    if (!sent && allowRelayQueue) {
      await _enqueuePendingRelayPacket(pkt, targetPeerId: targetPeer);
    }
  }

  Future<void> sendTypingSignal({
    required String conversationKey,
    required bool isTyping,
  }) async {
    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.typing,
      metadataJson: jsonEncode({'isTyping': isTyping}),
      allowRelayQueue: false,
    );
  }

  Future<void> markConversationRead(String conversationKey) async {
    final self = _account;
    if (self == null) return;
    final hasUnread = await db.getMessages(self.username, conversationKey);
    final anyUnseenIncoming = hasUnread.any(
      (m) => !m.isOutgoing && m.status != DeliveryStatus.read,
    );
    if (!anyUnseenIncoming) return;
    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.msgRead,
      allowRelayQueue: false,
    );
  }

  Future<void> sendReaction({
    required String conversationKey,
    required String messageId,
    required String emoji,
  }) async {
    final self = _account;
    if (self == null) return;
    final msg = await db.getMessageById(self.username, messageId);
    if (msg == null) return;
    final updated = Map<String, String>.from(msg.reactions);
    final me = self.username.toLowerCase();
    if (emoji.isEmpty || updated[me] == emoji) {
      updated.remove(me);
    } else {
      updated[me] = emoji;
    }
    await db.updateMessage(msg.copyWith(reactions: updated));
    onMessagesUpdated?.call(conversationKey);
    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.msgReact,
      ackForPacketId: messageId,
      metadataJson: jsonEncode({'messageId': messageId, 'emoji': emoji}),
    );
  }

  Future<void> editSentMessage({
    required String conversationKey,
    required String messageId,
    required String newContent,
  }) async {
    final self = _account;
    final clean = newContent.trim();
    if (self == null || clean.isEmpty) return;
    final msg = await db.getMessageById(self.username, messageId);
    if (msg == null || msg.isDeleted) return;
    await db.updateMessage(msg.copyWith(content: clean, isEdited: true));
    onMessagesUpdated?.call(conversationKey);
    onPeersUpdated?.call();
    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.msgEdit,
      ackForPacketId: messageId,
      metadataJson: jsonEncode({'messageId': messageId, 'newContent': clean}),
    );
  }

  Future<void> togglePinMessage({
    required String conversationKey,
    required String messageId,
    required bool pinned,
  }) async {
    final self = _account;
    if (self == null) return;
    final msg = await db.getMessageById(self.username, messageId);
    if (msg == null || msg.isDeleted) return;
    await db.updateMessage(msg.copyWith(isPinned: pinned));
    onMessagesUpdated?.call(conversationKey);
    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.msgPin,
      ackForPacketId: messageId,
      metadataJson: jsonEncode({'messageId': messageId, 'pinned': pinned}),
    );
  }

  Future<void> votePoll({
    required String conversationKey,
    required String messageId,
    required List<int> selectedIndices,
  }) async {
    final self = _account;
    if (self == null) return;
    final msg = await db.getMessageById(self.username, messageId);
    if (msg == null || msg.kind != MessageKind.poll) return;

    final pollData = Map<String, dynamic>.from(msg.metadataMap);
    final votesRaw = pollData['votes'];
    final votes = <String, List<int>>{};
    if (votesRaw is Map) {
      for (final e in votesRaw.entries) {
        if (e.value is List) {
          votes[e.key.toString()] = (e.value as List)
              .whereType<num>()
              .map((n) => n.toInt())
              .toList();
        }
      }
    }
    votes[self.username.toLowerCase()] = selectedIndices;
    pollData['votes'] = votes;
    await db.updateMessage(msg.copyWith(metadataJson: jsonEncode(pollData)));
    onMessagesUpdated?.call(conversationKey);

    await _dispatchControlPacketForConversation(
      conversationKey: conversationKey,
      type: MeshPacketType.pollVote,
      ackForPacketId: messageId,
      metadataJson: jsonEncode({
        'messageId': messageId,
        'selectedIndices': selectedIndices,
      }),
    );
  }

  Future<String?> forwardMessage({
    required ChatMessage source,
    required String targetConversationKey,
  }) async {
    final self = _account;
    if (self == null) return 'Not signed in';
    final isGroup = targetConversationKey.startsWith('group:');
    final group = isGroup
        ? await db.getGroup(self.username, targetConversationKey.substring(6))
        : null;
    if (isGroup && group == null) return 'Target group not found';

    switch (source.kind) {
      case MessageKind.image:
        if (source.mediaLocalPath != null &&
            await File(source.mediaLocalPath!).exists()) {
          if (group != null) {
            await sendGroupImageMessage(group, source.mediaLocalPath!);
          } else {
            await sendImageMessage(targetConversationKey, source.mediaLocalPath!);
          }
          return null;
        }
        return 'Image file not available on device';
      case MessageKind.video:
        if (source.mediaLocalPath != null &&
            await File(source.mediaLocalPath!).exists()) {
          return group != null
              ? sendGroupVideoMessage(group, source.mediaLocalPath!)
              : sendVideoMessage(targetConversationKey, source.mediaLocalPath!);
        }
        return 'Video file not available on device';
      case MessageKind.file:
        if (source.mediaLocalPath != null &&
            await File(source.mediaLocalPath!).exists()) {
          return group != null
              ? sendGroupFileMessage(group, source.mediaLocalPath!)
              : sendFileMessage(targetConversationKey, source.mediaLocalPath!);
        }
        return 'File not available on device';
      case MessageKind.audio:
        if (source.mediaLocalPath != null &&
            await File(source.mediaLocalPath!).exists()) {
          final meta = source.metadataMap;
          final dur = (meta['durationMs'] as num?)?.toInt() ?? 1000;
          final wf = (meta['waveform'] as List<dynamic>?)
              ?.whereType<num>()
              .map((n) => n.toInt())
              .toList();
          if (group != null) {
            await sendGroupVoiceNoteMessage(
              group,
              localPath: source.mediaLocalPath!,
              durationMs: dur,
              fileSizeBytes: source.fileSizeBytes,
              waveform: wf,
            );
          } else {
            await sendVoiceNoteMessage(
              targetConversationKey,
              localPath: source.mediaLocalPath!,
              durationMs: dur,
              fileSizeBytes: source.fileSizeBytes,
              waveform: wf,
            );
          }
          return null;
        }
        return 'Voice note file not available';
      case MessageKind.location:
        final meta = source.metadataMap;
        final lat = (meta['lat'] as num?)?.toDouble();
        final lng = (meta['lng'] as num?)?.toDouble();
        if (lat != null && lng != null) {
          final acc = (meta['accuracy'] as num?)?.toDouble() ?? 0.0;
          final lbl = (meta['label'] as String?) ?? '';
          if (group != null) {
            await sendGroupLocationMessage(
              group,
              lat: lat,
              lng: lng,
              accuracy: acc,
              label: lbl,
            );
          } else {
            await sendLocationMessage(
              targetConversationKey,
              lat: lat,
              lng: lng,
              accuracy: acc,
              label: lbl,
            );
          }
          return null;
        }
        continue textFallback;
      case MessageKind.poll:
        final meta = source.metadataMap;
        final q = (meta['question'] as String?) ?? source.content;
        final opts = (meta['options'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            const <String>[];
        if (opts.length >= 2) {
          final multi = (meta['allowMultiple'] as bool?) ?? false;
          if (group != null) {
            await sendGroupPollMessage(
              group,
              question: q,
              options: opts,
              allowMultiple: multi,
            );
          } else {
            await sendPollMessage(
              targetConversationKey,
              question: q,
              options: opts,
              allowMultiple: multi,
            );
          }
          return null;
        }
        continue textFallback;
      textFallback:
      case MessageKind.text:
        if (group != null) {
          await sendGroupTextMessage(group, source.content);
        } else {
          await sendTextMessage(targetConversationKey, source.content);
        }
        return null;
    }
  }

  Future<void> postStory({
    required String kind,
    required String content,
    int bgColorValue = 0xFF0B6E5C,
    String? imagePath,
  }) async {
    final self = _account;
    if (self == null) return;
    final id = const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final expires = now + const Duration(hours: 24).inMilliseconds;
    String? savedPath;
    var payloadB64 = '';
    if (kind == 'image' && imagePath != null) {
      final compressed = await ImageCompressionService.compressAndSave(
        sourcePath: imagePath,
        messageId: 'story_$id',
      );
      if (compressed == null) return;
      savedPath = compressed.localPath;
      payloadB64 = base64Encode(compressed.jpegBytes);
    }

    final story = MeshStory(
      id: id,
      ownerUsername: self.username,
      authorUsername: self.username,
      authorDisplayName: self.displayName,
      authorAvatarBase64: self.avatarBase64,
      kind: kind,
      content: content,
      bgColorValue: bgColorValue,
      mediaLocalPath: savedPath,
      createdAtMs: now,
      expiresAtMs: expires,
    );
    await db.upsertStory(story);
    onStoriesUpdated?.call();

    final pkt = await _signPacket(
      self,
      MeshPacket(
        packetId: id,
        type: MeshPacketType.storyPost,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        senderAvatarBase64: self.avatarBase64,
        receiverId: MeshPacket.broadcastTarget,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        pathTrace: [self.username.toLowerCase()],
        encryptedPayload: payloadB64,
        metadataJson: jsonEncode({
          'kind': kind,
          'content': content,
          'bgColorValue': bgColorValue,
          'createdAtMs': now,
          'expiresAtMs': expires,
        }),
        senderIp: _localIp,
        timestamp: now,
      ),
    );
    _router.markPacketSeenLocally(pkt.packetId);
    final bytes = pkt.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, bytes);
    }
    if (_bleService.hasOpenBleOnlyLink && kind == 'text') {
      await _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': pkt.toJson(),
      });
    }
    notifyListeners();
  }

  Future<void> markStoryViewed(MeshStory story) async {
    final self = _account;
    if (self == null) return;
    final me = self.username.toLowerCase();
    if (story.authorUsername.toLowerCase() == me || story.viewers.contains(me)) {
      return;
    }
    await db.addStoryViewer(
      ownerUsername: self.username,
      storyId: story.id,
      viewerUsername: me,
    );
    onStoriesUpdated?.call();
    await _dispatchControlPacketForConversation(
      conversationKey: story.authorUsername,
      type: MeshPacketType.storyView,
      ackForPacketId: story.id,
      allowRelayQueue: false,
    );
  }

  Future<void> _enqueuePendingRelayPacket(
    MeshPacket packet, {
    required String targetPeerId,
    String? mediaLocalPath,
  }) async {
    if (packet.type == MeshPacketType.callOffer ||
        packet.type == MeshPacketType.videoCallOffer ||
        packet.type == MeshPacketType.callAccept ||
        packet.type == MeshPacketType.videoCallAccept ||
        packet.type == MeshPacketType.callDecline ||
        packet.type == MeshPacketType.videoCallDecline ||
        packet.type == MeshPacketType.callEnd ||
        packet.type == MeshPacketType.videoCallEnd) {
      return;
    }
    final self = _account;
    if (self == null || targetPeerId.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = PendingRelayEntry(
      id: '${packet.packetId}:$targetPeerId',
      ownerUsername: self.username,
      targetPeerId: targetPeerId.trim().toLowerCase(),
      packetType: packet.type.name,
      serializedPacketJson: jsonEncode(packet.toJson()),
      mediaLocalPath: mediaLocalPath,
      createdAtMs: now,
      expiresAtMs: now + 24 * 60 * 60 * 1000,
    );
    await db.enqueuePendingRelay(entry);
  }

  Future<void> _flushPendingRelayQueue() async {
    final self = _account;
    if (self == null || !_isRunning || _pauseDataMuleForVoiceCall) return;
    final queue = await db.getPendingRelayQueue(self.username);
    if (queue.isEmpty) return;

    for (final entry in queue) {
      try {
        final rawMap =
            jsonDecode(entry.serializedPacketJson) as Map<String, dynamic>;
        final pkt = MeshPacket.fromJson(rawMap);
        if (pkt == null ||
            pkt.type == MeshPacketType.callOffer ||
            pkt.type == MeshPacketType.videoCallOffer) {
          await db.removePendingRelay(entry.id);
          continue;
        }
        final visited = pkt.visitedNodes
            .map((e) => e.trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toSet();
        final tcpLinks = _router
            .resolveOutboundLinks(
              targetPeerId: entry.targetPeerId,
              visitedNodes: visited,
            )
            .where((l) => _activeSockets[l] != null && !_activeSockets[l]!.closed)
            .toList();

        var sent = false;
        if (tcpLinks.isNotEmpty) {
          final bytes = pkt.toJsonBytes();
          for (final l in tcpLinks) {
            if (_sendFrame(l, bytes)) sent = true;
          }
        }
        if (!sent && _bleService.deviceIdForUsername(entry.targetPeerId) != null) {
          sent = await _bleService.sendJsonFrameToPeer(
            entry.targetPeerId,
            {'t': 'mesh_pkt', 'pkt': pkt.toJson()},
            bypassWifiCheck: true,
          );
        }
        if (sent) {
          await db.removePendingRelay(entry.id);
          if (pkt.senderId == self.username) {
            await db.updateMessageDelivery(
              messageId: pkt.packetId,
              status: DeliveryStatus.sent,
              hopCount: pkt.hopsTraversed,
              viaPath: 'Store-Carry-Forward',
            );
            onMessagesUpdated?.call(
              pkt.groupId.isNotEmpty ? 'group:${pkt.groupId}' : entry.targetPeerId,
            );
          }
          _appendEvent('Delivered queued Store-Carry-Forward packet -> @${entry.targetPeerId}');
        }
      } catch (_) {}
    }
  }

  Future<void> _sendBleCallAudioFrame({
    required String targetPeerUsername,
    required String callId,
    required int seq,
    required Uint8List compressedUlawBytes,
  }) async {
    final self = _account;
    if (self == null ||
        !_isRunning ||
        compressedUlawBytes.isEmpty ||
        _bleVoiceSendInFlight) {
      return;
    }
    final normTarget = targetPeerUsername.trim().toLowerCase();
    if (!_savedFriendUsernames.contains(normTarget)) return;
    _bleVoiceSendInFlight = true;
    try {
      final pkt = MeshPacket(
        type: MeshPacketType.voicePcm,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        receiverId: normTarget,
        hopCount: 0,
        maxHops: 1,
        visitedNodes: [self.username],
        pathTrace: [self.username.toLowerCase()],
        encryptedPayload: base64Encode(compressedUlawBytes),
        iv: 'raw',
        ackForPacketId: callId,
        senderIp: _localIp,
        senderTcpPort: activeTcpPort,
        senderUdpPort: activeUdpPort,
        metadataJson: jsonEncode({'seq': seq, 'codec': 'ulaw8k'}),
      );
      await _bleService
          .sendJsonFrameToPeer(
            normTarget,
            {'t': 'mesh_pkt', 'pkt': pkt.toJson()},
            allowConnect: true,
            bypassWifiCheck: true,
          )
          .timeout(const Duration(milliseconds: 1200), onTimeout: () => false);
    } catch (_) {
    } finally {
      _bleVoiceSendInFlight = false;
    }
  }

  Future<void> _sendRoutedCallMediaFrame({
    required String targetPeerUsername,
    required String callId,
    required bool isVideoFrame,
    required int seq,
    required Uint8List payload,
  }) async {
    // Live voice audio frames strictly use pure UDP (no TCP fallback allowed).
    if (!isVideoFrame) return;
    final self = _account;
    if (self == null || !_isRunning || payload.isEmpty) return;
    final normTarget = targetPeerUsername.trim().toLowerCase();
    if (!_savedFriendUsernames.contains(normTarget)) return;
    final route = _router.getRoute(normTarget);
    final hasWifiRoute = route != null &&
        route.isWifiTransport &&
        !route.nextHopLinkId.startsWith('ble:');
    if (!hasWifiRoute) {
      if (!isVideoFrame) {
        final ulaw = VoiceCallEngine.encodePcm16ToUlaw8k(payload);
        if (ulaw.isNotEmpty) {
          await _sendBleCallAudioFrame(
            targetPeerUsername: normTarget,
            callId: callId,
            seq: seq,
            compressedUlawBytes: ulaw,
          );
        }
      }
      return;
    }
    final pkt = MeshPacket(
      type: isVideoFrame ? MeshPacketType.videoFrame : MeshPacketType.voicePcm,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      receiverId: normTarget,
      hopCount: 0,
      maxHops: _effectiveOutgoingMaxHops,
      visitedNodes: [self.username],
      pathTrace: [self.username.toLowerCase()],
      encryptedPayload: base64Encode(payload),
      iv: 'raw',
      ackForPacketId: callId,
      senderIp: _localIp,
      senderTcpPort: activeTcpPort,
      senderUdpPort: activeUdpPort,
      metadataJson: jsonEncode({'seq': seq}),
    );
    final bytes = pkt.toJsonBytes();
    for (final link in _router.resolveOutboundLinks(targetPeerId: normTarget)) {
      if (!link.startsWith('ble:')) {
        _sendFrame(link, bytes);
      }
    }
  }

  Future<void> startVideoCall(PeerContact peer) =>
      startVoiceCall(peer, isVideo: true);

  Future<void> startVoiceCall(PeerContact peer, {bool isVideo = false}) async {
    final self = _account;
    if (self == null) return;
    final normPeer = peer.username.trim().toLowerCase();
    if (!peer.isFriend && !_savedFriendUsernames.contains(normPeer)) {
      _appendEvent(
        '${isVideo ? "Video" : "Voice"} call allowed only with Saved Friends',
      );
      notifyListeners();
      return;
    }

    await _refreshLocalIps();
    final directTarget = _resolvePeerDirectTarget(peer.username, peerHint: peer);
    final lockedIp = directTarget?.ip ?? _resolveLockedWifiIp(peer.username);
    final peerIp = (lockedIp != null && _isValidIpv4(lockedIp))
        ? lockedIp
        : peer.effectiveWifiIp;
    final hasValidWifiIp = peerIp != null && _isValidIpv4(peerIp);
    final route = _router.getRoute(peer.username);
    final bleDeviceId = _bleService.deviceIdForUsername(normPeer) ??
        peer.effectiveBleDeviceId ??
        _discoveredPeers[normPeer]?.bleDeviceId;
    final hasBleLink = bleDeviceId != null && bleDeviceId.isNotEmpty;

    final isDirectWifi = hasValidWifiIp &&
        (peer.reachability != PeerReachability.meshRelay || peer.hopCount <= 1);

    var trustedMultiHopWifi = false;
    var resolvedHopCount = 1;
    if (!isDirectWifi &&
        route != null &&
        route.isWifiTransport &&
        !route.nextHopLinkId.startsWith('ble:') &&
        _activeSockets.containsKey(route.nextHopLinkId)) {
      final normSelf = self.username.trim().toLowerCase();
      trustedMultiHopWifi = route.pathTrace.every((h) {
        final normHop = h.trim().toLowerCase();
        return normHop.isEmpty ||
            normHop == normSelf ||
            normHop == normPeer ||
            _savedFriendUsernames.contains(normHop);
      });
      resolvedHopCount = route.hopCount < 1 ? 1 : route.hopCount;
    }

    final hasWifiMeshLinks =
        _router.resolveOutboundLinks(targetPeerId: peer.username).any((l) => !l.startsWith('ble:'));
    final isReachableViaAny = isDirectWifi ||
        trustedMultiHopWifi ||
        hasValidWifiIp ||
        hasWifiMeshLinks ||
        hasBleLink ||
        peer.reachability != PeerReachability.offline;
    if (!isReachableViaAny) {
      _appendEvent(
        '${isVideo ? "Video" : "Voice"} call unavailable: Saved Friend @$normPeer is offline on Wi-Fi & BLE',
      );
      notifyListeners();
      return;
    }
    final isMultiHop = !hasValidWifiIp && trustedMultiHopWifi;
    final isBleFallback = !hasValidWifiIp && !trustedMultiHopWifi;

    final permOk = isVideo
        ? await voiceCallEngine.ensureVideoPermissions()
        : await voiceCallEngine.ensureMicrophonePermission();
    if (!permOk) {
      _appendEvent(
        '${isVideo ? "Video" : "Voice"} call blocked: ${isVideo ? "Camera/Microphone" : "Microphone"} permission needed',
      );
      notifyListeners();
      return;
    }
    await _ensurePersistentListenersAlive();

    await voiceCallEngine.ensureSocketBound();
    final advertisedVoicePort = voiceCallEngine.boundVoicePort;
    final callId = const Uuid().v4();
    final peerTcpPort = directTarget?.tcpPort ?? peer.tcpPort;
    final peerUdpPort = directTarget?.udpPort ?? peer.udpPort;

    voiceCallEngine.setOutgoingRinging(
      callId: callId,
      peerUsername: peer.username,
      peerDisplayName: peer.displayName,
      peerAvatarBase64: peer.avatarBase64,
      peerIp: hasValidWifiIp ? peerIp : null,
      peerUdpPort: VoiceCallEngine.defaultVoiceUdpPort,
      isVideoCall: isVideo,
      isMultiHopRelay: isMultiHop,
      hopCount: resolvedHopCount,
      isBleFallback: isBleFallback,
    );

    if (hasValidWifiIp &&
        _router.resolveOutboundLinks(targetPeerId: peer.username).isEmpty) {
      unawaited(_connectTcp(peerIp, peerTcpPort));
    }

    final offer = MeshPacket(
      packetId: callId,
      type: isVideo ? MeshPacketType.videoCallOffer : MeshPacketType.callOffer,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      senderAvatarBase64: self.avatarBase64,
      receiverId: peer.username,
      hopCount: 0,
      maxHops: isMultiHop ? _effectiveOutgoingMaxHops : 2,
      visitedNodes: [self.username],
      pathTrace: [self.username.toLowerCase()],
      senderIp: _localIp,
      senderTcpPort: activeTcpPort,
      senderUdpPort: activeUdpPort,
      voiceUdpPort: advertisedVoicePort,
    );
    _router.markPacketSeenLocally(offer.packetId);
    final tcpBytes = offer.toJsonBytes();
    final bleFrame = {'t': 'mesh_pkt', 'pkt': offer.toJson()};

    final udpPayload = {
      'type': isVideo ? 'CALL_VIDEO_INVITE' : 'CALL_INVITE',
      'callId': callId,
      'senderId': self.username,
      'senderName': self.displayName,
      'senderAvatarBase64': self.avatarBase64,
      'receiverId': peer.username,
      'tcpPort': activeTcpPort,
      'udpPort': activeUdpPort,
      'voiceUdpPort': advertisedVoicePort,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    // Emit urgent CALL BLE wakeup pulse so nearby sleeping phones wake immediately.
    _emitWakeupPulseForFlag(wakeFlagCall, durationMs: 7000);

    // Simultaneous Wi-Fi UDP/TCP + BLE CALL_INVITE with 3 fast retries (0ms, 500ms, 1000ms)
    unawaited(() async {
      for (var attempt = 0; attempt < 3; attempt++) {
        final cur = voiceCallEngine.state;
        if (cur.callId != callId || cur.phase != VoiceCallPhase.outgoingRinging) {
          break;
        }
        for (final link in _router.resolveOutboundLinks(targetPeerId: peer.username)) {
          if (!link.startsWith('ble:')) {
            _sendFrame(link, tcpBytes);
          }
        }
        final futures = <Future<Object?>>[];
        if (hasValidWifiIp) {
          futures.addAll([
            _directTcpSendPacket(peerIp, peerTcpPort, tcpBytes),
            _sendUdpPacketToHost(peerIp, offer, udpPort: peerUdpPort),
            _sendUdpSignal(peerIp, udpPayload, port: peerUdpPort),
          ]);
          if (peerUdpPort != meshUdpPort) {
            futures.add(_sendUdpSignal(peerIp, udpPayload, port: meshUdpPort));
          }
        }
        if (hasBleLink) {
          futures.add(
            _bleService.sendJsonFrame(
              bleDeviceId,
              bleFrame,
              allowConnect: true,
              bypassWifiCheck: true,
            ),
          );
        } else {
          futures.add(
            _bleService.sendJsonFrameToPeer(
              peer.username,
              bleFrame,
              allowConnect: true,
              bypassWifiCheck: true,
            ),
          );
        }
        if (futures.isNotEmpty) {
          await Future.wait(futures);
        }
        _appendEvent(
          isMultiHop
              ? 'Sent Mesh+BLE ${isVideo ? "CALL_VIDEO_INVITE" : "CALL_INVITE"} (${attempt + 1}/3) -> @${peer.username}'
              : hasValidWifiIp
                  ? 'Sent Wi-Fi+BLE ${isVideo ? "CALL_VIDEO_INVITE" : "CALL_INVITE"} (${attempt + 1}/3) -> @${peer.username} ($peerIp)'
                  : 'Sent BLE ${isVideo ? "CALL_VIDEO_INVITE" : "CALL_INVITE"} (${attempt + 1}/3) -> @${peer.username}',
        );
        if (attempt < 2) {
          await Future.delayed(const Duration(milliseconds: 500));
        }
      }
    }());
  }

  Future<void> acceptIncomingCall() async {
    final self = _account;
    final call = voiceCallEngine.state;
    if (self == null || call.phase != VoiceCallPhase.incomingRinging) return;

    unawaited(
      PlatformBridge.cancelIncomingCallNotification(
        peerUsername: call.peerUsername,
        callId: call.callId,
      ),
    );

    final permOk = call.isVideoCall
        ? await voiceCallEngine.ensureVideoPermissions()
        : await voiceCallEngine.ensureMicrophonePermission();
    if (!permOk) {
      _appendEvent('Incoming call permission denied');
      await declineOrEndCall();
      return;
    }

    final replyRoute = _incomingCallReplyRoutes.remove(call.callId);
    final socketReplyIp = replyRoute?.tcpLinkId != null
        ? _activeSockets[replyRoute!.tcpLinkId]?.remoteIp
        : null;
    final directTarget = _resolvePeerDirectTarget(call.peerUsername);
    final lockedIp = directTarget?.ip ?? _resolveLockedWifiIp(call.peerUsername);
    final peerIp = [
      replyRoute?.udpIp,
      socketReplyIp,
      lockedIp,
      call.peerIp,
    ].firstWhere(
      (ip) => ip != null && _isValidIpv4(ip),
      orElse: () => call.peerIp,
    );
    final peerTcpPort = directTarget?.tcpPort ?? meshTcpPort;
    final peerUdpPort = directTarget?.udpPort ?? meshUdpPort;

    await voiceCallEngine.ensureSocketBound();
    final advertisedVoicePort = voiceCallEngine.boundVoicePort;

    final hasValidDirectIp = peerIp != null && _isValidIpv4(peerIp);
    final isBleFallback = !call.isMultiHopRelay && !hasValidDirectIp;

    final accept = MeshPacket(
      type: call.isVideoCall
          ? MeshPacketType.videoCallAccept
          : MeshPacketType.callAccept,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      senderAvatarBase64: self.avatarBase64,
      receiverId: call.peerUsername,
      hopCount: 0,
      maxHops: call.isMultiHopRelay ? _effectiveOutgoingMaxHops : 2,
      visitedNodes: [self.username],
      pathTrace: [self.username.toLowerCase()],
      ackForPacketId: call.callId,
      senderIp: _localIp,
      senderTcpPort: activeTcpPort,
      senderUdpPort: activeUdpPort,
      voiceUdpPort: advertisedVoicePort,
    );
    _router.markPacketSeenLocally(accept.packetId);
    final bytes = accept.toJsonBytes();
    final bleAcceptFrame = {'t': 'mesh_pkt', 'pkt': accept.toJson()};

    final udpAccept = {
      'type': call.isVideoCall ? 'CALL_VIDEO_ACCEPT' : 'CALL_ACCEPT',
      'callId': call.callId,
      'senderId': self.username,
      'senderName': self.displayName,
      'receiverId': call.peerUsername,
      'tcpPort': activeTcpPort,
      'udpPort': activeUdpPort,
      'voiceUdpPort': advertisedVoicePort,
    };

    Future<void> dispatchAcceptReply() async {
      final tcpLinks = <String>{
        if (replyRoute?.tcpLinkId != null &&
            replyRoute!.tcpLinkId!.isNotEmpty &&
            !replyRoute.tcpLinkId!.startsWith('ble:') &&
            _activeSockets[replyRoute.tcpLinkId!] != null &&
            !_activeSockets[replyRoute.tcpLinkId!]!.closed)
          replyRoute.tcpLinkId!,
        ..._router
            .resolveOutboundLinks(targetPeerId: call.peerUsername)
            .where((l) => !l.startsWith('ble:')),
      };
      for (final link in tcpLinks) {
        _sendFrame(link, bytes);
      }
      final futures = <Future<Object?>>[
        _bleService.sendJsonFrameToPeer(
          call.peerUsername,
          bleAcceptFrame,
          allowConnect: true,
          bypassWifiCheck: true,
        ),
      ];
      if (!call.isMultiHopRelay && hasValidDirectIp) {
        futures.addAll([
          _directTcpSendPacket(peerIp, peerTcpPort, bytes),
          _sendUdpPacketToHost(peerIp, accept, udpPort: peerUdpPort),
          _sendUdpSignal(peerIp, udpAccept, port: peerUdpPort),
        ]);
        final exactPort = replyRoute?.udpPort ?? 0;
        if (exactPort > 0 && exactPort != peerUdpPort) {
          futures.add(_sendUdpSignal(peerIp, udpAccept, port: exactPort));
        }
      }
      await Future.wait(futures);
    }

    // Send CALL_ACCEPT immediately BEFORE waiting on mic/camera initialization so caller stops ringing at once
    await dispatchAcceptReply();

    await voiceCallEngine.startActiveCall(
      remoteIp: call.isMultiHopRelay ? null : peerIp,
      remotePort: call.peerUdpPort > 0
          ? call.peerUdpPort
          : VoiceCallEngine.defaultVoiceUdpPort,
      isVideoCall: call.isVideoCall,
      isMultiHopRelay: call.isMultiHopRelay,
      hopCount: call.hopCount,
      isBleFallback: isBleFallback,
    );

    unawaited(() async {
      await _refreshLocalIps();
      await _ensurePersistentListenersAlive();
      await Future.delayed(const Duration(milliseconds: 200));
      if (voiceCallEngine.state.callId == call.callId &&
          voiceCallEngine.state.phase == VoiceCallPhase.active) {
        await dispatchAcceptReply();
      }
    }());
  }

  Future<void> declineOrEndCall() async {
    final self = _account;
    final call = voiceCallEngine.state;
    unawaited(
      PlatformBridge.cancelIncomingCallNotification(
        peerUsername: call.peerUsername.isNotEmpty ? call.peerUsername : null,
        callId: call.callId.isNotEmpty ? call.callId : null,
      ),
    );
    if (call.callId.isNotEmpty) {
      _incomingCallReplyRoutes.remove(call.callId);
    }
    if (self != null && call.isGroupCall && call.groupId.isNotEmpty) {
      final group = await db.getGroup(self.username, call.groupId);
      if (group != null) {
        final endPayload = <String, dynamic>{
          'type': 'GROUP_CALL_END',
          'callId': call.callId,
          'groupId': call.groupId,
          'senderId': self.username,
          'hopCount': 0,
          'maxHops': maxGroupCallHops,
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        };
        for (final member in MeshGroup.sanitizeMembers(group.members)) {
          if (member == self.username.toLowerCase()) continue;
          final target = _resolvePeerDirectTarget(member);
          final ip = target?.ip ?? _resolveLockedWifiIp(member);
          if (ip != null && _isValidIpv4(ip)) {
            unawaited(
              _sendUdpSignal(
                ip,
                endPayload,
                port: target?.udpPort ?? meshUdpPort,
              ),
            );
          }
        }
      }
      await voiceCallEngine.endCall('Group call ended');
      notifyListeners();
      return;
    }
    if (self != null && call.peerUsername.isNotEmpty) {
      final isDecline = call.phase == VoiceCallPhase.incomingRinging;
      final type = call.isVideoCall
          ? (isDecline
              ? MeshPacketType.videoCallDecline
              : MeshPacketType.videoCallEnd)
          : (isDecline ? MeshPacketType.callDecline : MeshPacketType.callEnd);
      final pkt = MeshPacket(
        type: type,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        receiverId: call.peerUsername,
        hopCount: 0,
        maxHops: call.isMultiHopRelay ? _effectiveOutgoingMaxHops : 2,
        visitedNodes: [self.username],
        pathTrace: [self.username.toLowerCase()],
        ackForPacketId: call.callId,
        senderIp: _localIp,
        senderTcpPort: activeTcpPort,
        senderUdpPort: activeUdpPort,
      );
      _router.markPacketSeenLocally(pkt.packetId);
      final bytes = pkt.toJsonBytes();
      for (final link in _router.resolveOutboundLinks(targetPeerId: call.peerUsername)) {
        if (!link.startsWith('ble:')) {
          _sendFrame(link, bytes);
        }
      }
      unawaited(
        _bleService.sendJsonFrameToPeer(
          call.peerUsername,
          {'t': 'mesh_pkt', 'pkt': pkt.toJson()},
          allowConnect: true,
          bypassWifiCheck: true,
        ),
      );
      final directTarget = _resolvePeerDirectTarget(call.peerUsername);
      final peerIp =
          call.peerIp ?? directTarget?.ip ?? _resolveLockedWifiIp(call.peerUsername);
      if (!call.isMultiHopRelay && peerIp != null && _isValidIpv4(peerIp)) {
        await Future.wait([
          _directTcpSendPacket(peerIp, directTarget?.tcpPort ?? meshTcpPort, bytes),
          _sendUdpPacketToHost(
            peerIp,
            pkt,
            udpPort: directTarget?.udpPort ?? meshUdpPort,
          ),
          _sendUdpSignal(
            peerIp,
            {
              'type': isDecline ? 'CALL_DECLINE' : 'CALL_END',
              'callId': call.callId,
              'senderId': self.username,
              'receiverId': call.peerUsername,
            },
            port: directTarget?.udpPort ?? meshUdpPort,
          ),
        ]);
      }
    }
    await voiceCallEngine.endCall();
  }

  Future<void> _syncRoutesToDb(
    List<MeshRouteEntry> routes, {
    bool markDirectAsFriends = false,
  }) async {
    final self = _account;
    if (self == null) return;
    final byId = {for (final r in routes) r.peerId: r};
    final existing = await db.getPeers(self.username);
    final existingMap = {for (final p in existing) p.username: p};

    final now = DateTime.now();
    final expirySec = adaptivePeerExpirySec;
    for (final peer in existing) {
      final route = byId[peer.username];
      final lastSeen = _peerLastSeen[peer.username.toLowerCase()];
      final hasFreshHeartbeat =
          lastSeen != null && now.difference(lastSeen).inSeconds <= expirySec;
      if (route == null &&
          !hasFreshHeartbeat &&
          peer.reachability != PeerReachability.offline) {
        await db.upsertPeer(
          peer.copyWith(
            reachability: PeerReachability.offline,
            hopCount: 0,
            clearViaPeerName: true,
            clearWifiIp: true,
            clearBleDeviceId: true,
            clearDeviceAddress: true,
          ),
        );
      }
    }

    for (final route in routes) {
      if (route.peerId == self.username) continue;
      final prev = existingMap[route.peerId];
      final lockedIp = _resolveLockedWifiIp(route.peerId);
      final resolvedWifi = lockedIp ??
          (route.ipAddress != null && _isValidIpv4(route.ipAddress)
              ? route.ipAddress
              : prev?.effectiveWifiIp);
      final shouldFriend = (prev?.isFriend ?? false) ||
          (markDirectAsFriends &&
              route.isDirect &&
              !_removedFriendIds.contains(route.peerId));
      if (isPeerBlocked(route.peerId)) continue;
      await db.upsertPeer(
        PeerContact(
          ownerUsername: self.username,
          username: route.peerId,
          displayName: route.displayName,
          publicKeyBase64: route.publicKeyBase64,
          signingPublicKeyBase64: prev?.signingPublicKeyBase64 ?? '',
          avatarBase64: route.avatarBase64.isNotEmpty
              ? route.avatarBase64
              : (prev?.avatarBase64 ?? ''),
          isFriend: shouldFriend,
          isBlocked: prev?.isBlocked ?? false,
          reachability: route.isDirect
              ? PeerReachability.directWifi
              : PeerReachability.meshRelay,
          hopCount: route.hopCount,
          viaPeerName: route.isDirect
              ? null
              : (_formatFriendlyPathTrace(
                    route.pathTrace,
                    excludePeerId: route.peerId,
                  ) ??
                  route.formatPathSummary(localUsername: self.username) ??
                  route.viaNodeName),
          wifiIp: resolvedWifi,
          bleDeviceId: prev?.effectiveBleDeviceId,
          lastIpAddress: resolvedWifi,
          deviceAddress: prev?.deviceAddress,
          lastMessagePreview: prev?.lastMessagePreview ?? '',
          lastSeenMs: DateTime.now().millisecondsSinceEpoch,
          unreadCount: prev?.unreadCount ?? 0,
          isMuted: prev?.isMuted ?? false,
        ),
      );
    }
    onPeersUpdated?.call();
  }

  Future<bool> _upsertPeerReachability({
    required String username,
    required String displayName,
    required String publicKey,
    String signingPublicKeyBase64 = '',
    String avatarBase64 = '',
    required PeerReachability reachability,
    required int hopCount,
    String? viaPeerName,
    String? wifiIp,
    String? bleDeviceId,
    String? lastIpAddress,
    String? deviceAddress,
    int tcpPort = meshTcpPort,
    int udpPort = meshUdpPort,
    bool markAsFriend = false,
    bool notifyUi = true,
  }) async {
    final self = _account;
    if (self == null) return false;
    final normKey = username.trim().toLowerCase();
    if (isPeerBlocked(normKey)) return false;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final prev = await db.getPeer(self.username, username);
    final betterName = (displayName.trim().isNotEmpty &&
            displayName.trim().toLowerCase() != normKey)
        ? displayName.trim()
        : (prev?.displayName ?? displayName);
    final lockedIp = _resolveLockedWifiIp(username);
    final resolvedWifi =
        lockedIp ?? wifiIp ?? lastIpAddress ?? prev?.effectiveWifiIp;
    final resolvedBle = bleDeviceId ?? prev?.effectiveBleDeviceId;
    final resolvedTcpPort =
        tcpPort > 0 ? tcpPort : (prev?.tcpPort ?? meshTcpPort);
    final resolvedUdpPort =
        udpPort > 0 ? udpPort : (prev?.udpPort ?? meshUdpPort);
    final shouldFriend = (prev?.isFriend ?? false) ||
        (markAsFriend && !_removedFriendIds.contains(normKey));
    final resolvedPubKey =
        publicKey.isEmpty ? (prev?.publicKeyBase64 ?? '') : publicKey;
    final resolvedSigningKey = signingPublicKeyBase64.isEmpty
        ? (prev?.signingPublicKeyBase64 ?? '')
        : signingPublicKeyBase64;
    final resolvedAvatar =
        avatarBase64.isNotEmpty ? avatarBase64 : (prev?.avatarBase64 ?? '');

    final lastWriteMs = _lastPeerDbWriteMs[normKey] ?? 0;
    final unchanged = prev != null &&
        prev.displayName == betterName &&
        prev.reachability == reachability &&
        prev.hopCount == hopCount &&
        prev.effectiveWifiIp == resolvedWifi &&
        prev.effectiveBleDeviceId == resolvedBle &&
        prev.tcpPort == resolvedTcpPort &&
        prev.udpPort == resolvedUdpPort &&
        prev.isFriend == shouldFriend &&
        prev.publicKeyBase64 == resolvedPubKey &&
        prev.signingPublicKeyBase64 == resolvedSigningKey &&
        prev.avatarBase64 == resolvedAvatar;
    if (unchanged && nowMs - lastWriteMs < 15000) {
      return false;
    }

    _lastPeerDbWriteMs[normKey] = nowMs;
    await db.upsertPeer(
      PeerContact(
        ownerUsername: self.username,
        username: username,
        displayName: betterName,
        publicKeyBase64: resolvedPubKey,
        signingPublicKeyBase64: resolvedSigningKey,
        avatarBase64: resolvedAvatar,
        isFriend: shouldFriend,
        isBlocked: prev?.isBlocked ?? false,
        reachability: reachability,
        hopCount: hopCount,
        viaPeerName: viaPeerName ?? prev?.viaPeerName,
        wifiIp: resolvedWifi,
        bleDeviceId: resolvedBle,
        lastIpAddress: resolvedWifi,
        deviceAddress: deviceAddress ?? prev?.deviceAddress,
        tcpPort: resolvedTcpPort,
        udpPort: resolvedUdpPort,
        lastMessagePreview: prev?.lastMessagePreview ?? '',
        lastSeenMs: nowMs,
        unreadCount: prev?.unreadCount ?? 0,
        isMuted: prev?.isMuted ?? false,
      ),
    );
    if (notifyUi) {
      onPeersUpdated?.call();
    }
    return true;
  }

  Future<void> _refreshLocalIps() async {
    final collected = <String>{};
    String? preferred;
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final iface in ifaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('lo') ||
            name.contains('docker') ||
            name.contains('veth') ||
            name.contains('tun')) {
          continue;
        }
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          final ip = addr.address;
          collected.add(ip);
          if (ip.startsWith('10.42.0.')) {
            preferred = ip;
          } else if (preferred == null &&
              (name.contains('wl') ||
                  name.contains('wifi') ||
                  ip.startsWith('192.168.'))) {
            preferred = ip;
          }
        }
      }
    } catch (_) {}
    final nextLocal = preferred ?? (collected.isNotEmpty ? collected.first : null);
    final changed = _localIp != nextLocal || _localIps.length != collected.length;
    _localIps = collected;
    _localIp = nextLocal;
    if (changed && _localIp != null) {
      unawaited(_bleService.updateSelfWifiIp(_localIp, _localIps.toList()));
    }
  }

  Future<String?> _findLocalWifiIp() async {
    await _refreshLocalIps();
    return _localIp;
  }

  void updateOwnGpsFix(GpsFix? fix) {
    if (fix == null) {
      _ownGpsFilter.reset();
      _latestOwnGps = null;
      notifyListeners();
      return;
    }
    final smoothed = _ownGpsFilter.ingest(
      lat: fix.lat,
      lng: fix.lng,
      accuracy: fix.accuracy,
      speed: fix.speed,
      timestampMs: fix.timestampMs,
      incomingCached: fix.isCached,
    );
    if (smoothed == null) return;
    if (smoothed.isCached) {
      final prev = _latestOwnGps;
      if (prev != null && !prev.isCached) {
        _latestOwnGps = prev.copyWith(isCached: true);
        notifyListeners();
      }
      return;
    }
    _latestOwnGps = GpsFix(
      lat: smoothed.lat,
      lng: smoothed.lng,
      accuracy: smoothed.accuracy,
      altitude: fix.altitude,
      speed: fix.speed.isFinite ? fix.speed : 0.0,
      satellites: fix.satellites > 0 ? fix.satellites : (_latestOwnGps?.satellites ?? 0),
      visibleSatellites: fix.visibleSatellites > 0
          ? fix.visibleSatellites
          : (_latestOwnGps?.visibleSatellites ?? 0),
      provider: fix.provider,
      timestampMs: fix.timestampMs,
      isRelayed: fix.isRelayed,
      relayedFromPeer: fix.relayedFromPeer,
      isCached: false,
    );
    notifyListeners();
  }

  Future<void> syncOwnGpsToMesh({bool force = false}) async {
    final self = _account;
    final fix = _latestOwnGps;
    if (self == null || fix == null) return;
    if (!fix.isCached && !fix.isHighPrecision) return;
    if (!OfflineLocationHelper.isValidCoordinate(fix.lat, fix.lng)) return;
    if (!_settings.offlineGpsEnabled) return;
    if (!force && !_settings.tacticalRadarEnabled && Platform.isAndroid == false) {
      return;
    }
    if (!force &&
        !_settings.tacticalRadarEnabled &&
        _activeSockets.isEmpty &&
        !_bleService.hasOpenBleOnlyLink) {
      return;
    }
    if (_activeSockets.isEmpty && !_bleService.hasOpenBleOnlyLink) {
      return;
    }

    final pkt = await _signPacket(
      self,
      MeshPacket(
        type: MeshPacketType.peerGpsSync,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        senderAvatarBase64: self.avatarBase64,
        receiverId: MeshPacket.broadcastTarget,
        hopCount: 0,
        maxHops: 2,
        visitedNodes: [self.username],
        senderIp: _localIp,
        metadataJson: jsonEncode({
          'lat': fix.lat,
          'lng': fix.lng,
          'accuracy': fix.accuracy,
          'altitude': fix.altitude,
          'speed': fix.speed,
          'satellites': fix.satellites,
          'provider': fix.provider,
          'timestampMs': fix.timestampMs,
          'cached': fix.isCached,
        }),
      ),
    );
    _router.markPacketSeenLocally(pkt.packetId);
    final bytes = pkt.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, bytes);
    }
    if (_bleService.hasOpenBleOnlyLink) {
      await _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': pkt.toJson(),
      });
    }
  }

  Future<void> _handleIncomingPeerGpsSync(
    LocalAccount self,
    MeshPacket packet,
  ) async {
    final sender = packet.senderId.trim().toLowerCase();
    if (sender.isEmpty || sender == self.username.toLowerCase()) return;
    final meta = _decodeMetadata(packet.metadataJson);
    final lat = (meta['lat'] as num?)?.toDouble();
    final lng = (meta['lng'] as num?)?.toDouble();
    if (!OfflineLocationHelper.isValidCoordinate(lat, lng)) return;
    final acc = (meta['accuracy'] as num?)?.toDouble() ?? 0.0;
    final speed = (meta['speed'] as num?)?.toDouble() ?? 0.0;
    final isCached = (meta['cached'] as bool?) ?? (meta['isCached'] as bool?) ?? false;
    // Reject coarse cell/network GPS fixes (> 20m or missing accuracy), stale (> 10s), and speed spikes (> 40 m/s)
    if (acc.isNaN || acc.isInfinite || acc <= 0.0 || acc > 20.0) return;
    if (!isCached && speed.isFinite && speed.abs() > 40.0) return;
    final alt = (meta['altitude'] as num?)?.toDouble() ?? 0.0;
    final sats = (meta['satellites'] as num?)?.toInt() ?? 0;
    final provider = (meta['provider'] as String?) ?? 'gps';
    final ts = (meta['timestampMs'] as num?)?.toInt() ?? packet.timestamp;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!isCached && ts > 0 && (nowMs - ts).abs() > 10000) return;

    await _recordPeerGpsPin(
      self: self,
      senderUsername: sender,
      senderDisplayName: packet.senderName,
      senderPublicKeyBase64: packet.senderPublicKey,
      senderAvatarBase64: packet.senderAvatarBase64,
      lat: lat!,
      lng: lng!,
      accuracy: acc,
      altitude: alt,
      timestampMs: ts,
      hopCount: packet.hopsTraversed,
      viaPeerName: packet.visitedNodes.length > 1
          ? packet.visitedNodes[packet.visitedNodes.length - 1]
          : null,
    );

    if (!Platform.isAndroid) {
      // Never reset or overwrite the Desktop anchor from cached or weak GPS packets.
      // Keep the last valid lock permanently until a new fresh high-precision (<= 20m, <= 10s) reading arrives.
      if (!isCached && acc > 0.0 && acc <= 20.0) {
        final curAnchor = _relayedPhoneGps;
        if (!_desktopAnchorLocked || curAnchor == null) {
          _relayedPhoneGps = GpsFix(
            lat: lat,
            lng: lng,
            accuracy: acc,
            altitude: alt,
            speed: speed,
            satellites: sats,
            provider: provider,
            timestampMs: ts,
            isRelayed: true,
            relayedFromPeer: sender,
            isCached: false,
          );
          _desktopAnchorLocked = true;
          _appendEvent(
            'Desktop GPS anchor locked (±${acc.toStringAsFixed(1)}m from @$sender)',
          );
        } else {
          final movedMeters = OfflineLocationHelper.distanceMeters(
            curAnchor.lat,
            curAnchor.lng,
            lat,
            lng,
          );
          // Smoothly update anchor ONLY if the phone moves > 5 meters with high precision (<= 20m).
          if (movedMeters > 5.0) {
            final smoothedLat = curAnchor.lat * 0.35 + lat * 0.65;
            final smoothedLng = curAnchor.lng * 0.35 + lng * 0.65;
            _relayedPhoneGps = GpsFix(
              lat: smoothedLat,
              lng: smoothedLng,
              accuracy: acc,
              altitude: alt,
              speed: speed,
              satellites: sats,
              provider: provider,
              timestampMs: ts,
              isRelayed: true,
              relayedFromPeer: sender,
              isCached: false,
            );
            _appendEvent(
              'Desktop GPS anchor smoothly updated (+${movedMeters.toStringAsFixed(1)}m, ±${acc.toStringAsFixed(1)}m)',
            );
          }
        }
      }
    }
    notifyListeners();
  }

  Future<void> _recordPeerGpsPin({
    required LocalAccount self,
    required String senderUsername,
    required String senderDisplayName,
    String senderPublicKeyBase64 = '',
    required String senderAvatarBase64,
    required double lat,
    required double lng,
    required double accuracy,
    required double altitude,
    required int timestampMs,
    required int hopCount,
    String? viaPeerName,
    bool? isSos,
    int? batteryPercent,
  }) async {
    if (senderUsername.isEmpty || senderUsername == self.username.toLowerCase()) {
      return;
    }
    final existingPeer = await db.getPeer(self.username, senderUsername);
    final prevPin = _radarPeerPins[senderUsername];
    final resolvedName = senderDisplayName.trim().isNotEmpty
        ? senderDisplayName.trim()
        : (existingPeer?.displayName ?? senderUsername);
    final resolvedPubKey = senderPublicKeyBase64.isNotEmpty
        ? senderPublicKeyBase64
        : (existingPeer?.publicKeyBase64 ?? prevPin?.publicKeyBase64 ?? '');
    final resolvedAvatar = senderAvatarBase64.isNotEmpty
        ? senderAvatarBase64
        : (existingPeer?.avatarBase64 ?? prevPin?.avatarBase64 ?? '');

    var resolvedLat = lat;
    var resolvedLng = lng;
    var resolvedAcc = accuracy;
    if (prevPin != null && isSos != true) {
      final moved = OfflineLocationHelper.distanceMeters(
        prevPin.lat,
        prevPin.lng,
        lat,
        lng,
      );
      final betterFix = accuracy > 0.0 &&
          accuracy <= 5.0 &&
          (prevPin.accuracy <= 0.0 ||
              prevPin.accuracy > 5.0 ||
              accuracy + 0.5 < prevPin.accuracy);
      if (moved < 3.0 && !betterFix) {
        resolvedLat = prevPin.lat;
        resolvedLng = prevPin.lng;
        if (prevPin.accuracy > 0.0 && prevPin.accuracy < accuracy) {
          resolvedAcc = prevPin.accuracy;
        }
      }
    }

    _radarPeerPins[senderUsername] = RadarPeerPin(
      username: senderUsername,
      displayName: resolvedName,
      publicKeyBase64: resolvedPubKey,
      avatarBase64: resolvedAvatar,
      lat: resolvedLat,
      lng: resolvedLng,
      accuracy: resolvedAcc,
      altitude: altitude,
      lastSeenMs: timestampMs > 0 ? timestampMs : DateTime.now().millisecondsSinceEpoch,
      isOnline: true,
      isSos: isSos ?? prevPin?.isSos ?? _activeSosAlerts.containsKey(senderUsername),
      viaPeerName: viaPeerName ?? prevPin?.viaPeerName,
      hopCount: hopCount,
      batteryPercent: batteryPercent ?? prevPin?.batteryPercent,
    );
  }

  Future<void> triggerSos({
    GpsFix? currentFix,
    required int batteryPercent,
    SosScope scope = SosScope.friendsOnly,
  }) async {
    final self = _account;
    if (self == null) return;
    _activeSelfSosAlertId ??= const Uuid().v4();
    _activeSelfSosScope = scope;
    _isSelfSosActive = true;
    if (currentFix != null) {
      _latestOwnGps = currentFix;
    }
    if (_isLowPowerStandby) {
      await _exitLowPowerStandby(self);
    }
    if (Platform.isAndroid &&
        _activeSockets.isEmpty &&
        !(await _hasExistingWifiNetwork())) {
      unawaited(
        _evaluateDynamicGroupOwnerElection(
          force: true,
          allowWhenNoWifiTransfer: true,
        ),
      );
    }

    await _broadcastSosPacket(batteryPercent: batteryPercent, scope: scope);
    _sosBroadcastTimer?.cancel();
    _sosBroadcastTimer = Timer.periodic(const Duration(seconds: 12), (_) async {
      if (!_isSelfSosActive) return;
      final telem = await PlatformBridge.getBatteryTelemetry();
      final pct = (telem['batteryPercent'] as num?)?.toInt() ?? batteryPercent;
      await _broadcastSosPacket(
        batteryPercent: pct,
        scope: _activeSelfSosScope,
      );
    });
    _appendEvent(
      scope == SosScope.publicAll
          ? 'PUBLIC DISASTER SOS BEACON ACTIVE (multi-hop + nearby broadcast)'
          : 'EMERGENCY SOS BEACON ACTIVE (Saved Friends only, silent multi-hop relay)',
    );
    notifyListeners();
  }

  Future<void> _broadcastSosPacket({
    required int batteryPercent,
    SosScope? scope,
  }) async {
    final self = _account;
    if (self == null) return;
    final effectiveScope = scope ?? _activeSelfSosScope;
    final fix = _latestOwnGps ?? _relayedPhoneGps;
    final now = DateTime.now().millisecondsSinceEpoch;
    final alertId = _activeSelfSosAlertId ?? const Uuid().v4();
    final lat = fix?.lat ?? 0.0;
    final lng = fix?.lng ?? 0.0;
    final acc = fix?.accuracy ?? 0.0;
    final alt = fix?.altitude ?? 0.0;

    List<String> targetFriendIds = const [];
    if (effectiveScope == SosScope.friendsOnly) {
      final peers = await db.getPeers(self.username);
      targetFriendIds = peers
          .where((p) => p.isFriend)
          .map((p) => p.username.trim().toLowerCase())
          .where((u) => u.isNotEmpty)
          .toList();
    }

    final pkt = await _signPacket(
      self,
      MeshPacket(
        type: MeshPacketType.sosAlert,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        senderAvatarBase64: self.avatarBase64,
        receiverId: MeshPacket.broadcastTarget,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        senderIp: _localIp,
        senderTcpPort: meshTcpPort,
        senderUdpPort: meshUdpPort,
        timestamp: now,
        metadataJson: jsonEncode({
          'alertId': alertId,
          'lat': lat,
          'lng': lng,
          'accuracy': acc,
          'altitude': alt,
          'batteryPercent': batteryPercent,
          'timestampMs': now,
          'sosScope': effectiveScope.wireValue,
          if (targetFriendIds.isNotEmpty) 'targetFriendIds': targetFriendIds,
        }),
      ),
    );
    _router.markPacketSeenLocally(pkt.packetId);
    _emitWakeupPulseForFlag(wakeFlagSos, durationMs: 7000);
    unawaited(_internetSosBridge.publishSosPacket(pkt));

    final bytes = pkt.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, bytes);
    }
    final directIps = <String, ({int tcpPort, int udpPort})>{
      for (final locked in _lockedWifiPeers.values)
        if (_isValidIpv4(locked.ip))
          locked.ip: (tcpPort: locked.port, udpPort: locked.udpPort),
      for (final disc in _discoveredPeers.values)
        if (_isValidIpv4(disc.ipAddress))
          disc.ipAddress!: (tcpPort: disc.tcpPort, udpPort: disc.udpPort),
      for (final session in _activeSockets.values)
        if (_isValidIpv4(session.remoteIp))
          session.remoteIp: (tcpPort: meshTcpPort, udpPort: meshUdpPort),
    };
    for (final entry in directIps.entries) {
      unawaited(_directTcpSendPacket(entry.key, entry.value.tcpPort, bytes));
      unawaited(_sendUdpPacketToHost(entry.key, pkt, udpPort: entry.value.udpPort));
    }
    if (_bleService.hasOpenBleOnlyLink) {
      await _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': pkt.toJson(),
      });
    }
    final sock = _udpSocket;
    if (sock != null) {
      final udpStr =
          'SOS|$alertId|${self.username}|${self.displayName}|$lat|$lng|$acc|$alt|$batteryPercent|$now|${effectiveScope.wireValue}|${targetFriendIds.join(',')}';
      final udpPayload = utf8.encode(udpStr);
      final targets = <String>{
        multicastGroup,
        '255.255.255.255',
        '10.42.0.1',
        '10.42.0.255',
        ...directIps.keys,
      };
      for (final host in targets) {
        if (_localIps.contains(host)) continue;
        try {
          sock.send(udpPayload, InternetAddress(host), meshUdpPort);
        } catch (_) {}
      }
      unawaited(_sendUdpPacketToHost(multicastGroup, pkt));
      unawaited(_sendUdpPacketToHost('255.255.255.255', pkt));
    }
  }

  Future<void> stopSos() async {
    final self = _account;
    _sosBroadcastTimer?.cancel();
    _sosBroadcastTimer = null;
    _isSelfSosActive = false;
    _activeSelfSosAlertId = null;
    if (self == null) {
      notifyListeners();
      return;
    }

    final pkt = await _signPacket(
      self,
      MeshPacket(
        type: MeshPacketType.sosStop,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        receiverId: MeshPacket.broadcastTarget,
        hopCount: 0,
        maxHops: _effectiveOutgoingMaxHops,
        visitedNodes: [self.username],
        senderIp: _localIp,
        senderTcpPort: meshTcpPort,
        senderUdpPort: meshUdpPort,
      ),
    );
    _router.markPacketSeenLocally(pkt.packetId);
    unawaited(_internetSosBridge.publishSosPacket(pkt));
    final bytes = pkt.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, bytes);
    }
    for (final locked in _lockedWifiPeers.values) {
      if (_isValidIpv4(locked.ip)) {
        unawaited(_directTcpSendPacket(locked.ip, locked.port, bytes));
        unawaited(_sendUdpPacketToHost(locked.ip, pkt, udpPort: locked.udpPort));
      }
    }
    for (final disc in _discoveredPeers.values) {
      final ip = disc.ipAddress;
      if (ip != null && _isValidIpv4(ip)) {
        unawaited(_directTcpSendPacket(ip, disc.tcpPort, bytes));
        unawaited(_sendUdpPacketToHost(ip, pkt, udpPort: disc.udpPort));
      }
    }
    if (_bleService.hasOpenBleOnlyLink) {
      await _bleService.broadcastRawFrameToBleOnlyPeers({
        't': 'mesh_pkt',
        'pkt': pkt.toJson(),
      });
    }
    final sock = _udpSocket;
    if (sock != null) {
      final udpPayload = utf8.encode('SOS_STOP|${self.username}');
      for (final locked in _lockedWifiPeers.values) {
        try {
          sock.send(udpPayload, InternetAddress(locked.ip), locked.udpPort);
        } catch (_) {}
      }
      try {
        sock.send(udpPayload, InternetAddress(multicastGroup), meshUdpPort);
      } catch (_) {}
    }
    _appendEvent('Emergency SOS Beacon Stopped');
    if (Platform.isAndroid &&
        !_isAppForeground &&
        !_settings.disasterRescueModeEnabled &&
        !_isInWakeupTransferWindow) {
      await _enterLowPowerStandby();
    }
    notifyListeners();
  }

  Future<void> _handleRemoteInternetSosPacket(MeshPacket packet) async {
    final self = _account;
    if (self == null || !_isRunning) return;
    if (packet.type != MeshPacketType.sosAlert &&
        packet.type != MeshPacketType.sosStop) {
      return;
    }
    final senderNorm = packet.senderId.trim().toLowerCase();
    if (senderNorm.isEmpty ||
        senderNorm == self.username.toLowerCase() ||
        isPeerBlocked(senderNorm)) {
      return;
    }
    if (_router.hasSeenRecently(packet.packetId)) return;
    if (!await _verifyIncomingPacketSignature(self, packet)) return;
    _router.markPacketSeenLocally(packet.packetId);

    // Re-inject bridged SOS into local offline cluster
    final bytes = packet.toJsonBytes();
    for (final linkId in _activeSockets.keys.toList()) {
      _sendFrame(linkId, bytes);
    }
    if (_bleService.hasOpenBleOnlyLink) {
      unawaited(
        _bleService.broadcastRawFrameToBleOnlyPeers({
          't': 'mesh_pkt',
          'pkt': packet.toJson(),
        }),
      );
    }
    if (packet.type == MeshPacketType.sosAlert) {
      _emitWakeupPulseForFlag(wakeFlagSos, durationMs: 6000);
    }
    _appendEvent('Internet SOS Bridge relayed ${packet.type.name} from @$senderNorm');
    await _handleLocalDelivery(self, packet, 'internet_sos_bridge');
  }

  Future<void> _handleIncomingSosAlert({
    required LocalAccount self,
    required String alertId,
    required String senderUsername,
    required String senderDisplayName,
    String senderPublicKeyBase64 = '',
    required String senderAvatarBase64,
    required double lat,
    required double lng,
    required double accuracy,
    required double altitude,
    required int batteryPercent,
    required int timestampMs,
    required String viaPath,
    required int hopCount,
    SosScope sosScope = SosScope.friendsOnly,
    List<String> targetFriendIds = const [],
  }) async {
    if (senderUsername.isEmpty || senderUsername == self.username.toLowerCase()) {
      return;
    }
    final existingPeer = await db.getPeer(self.username, senderUsername);
    final isSavedFriend = existingPeer?.isFriend == true;
    final normSelf = self.username.trim().toLowerCase();
    final explicitlyTargeted = targetFriendIds.contains(normSelf);
    if (sosScope == SosScope.friendsOnly &&
        !isSavedFriend &&
        !explicitlyTargeted) {
      _appendEvent(
        'Relayed Friends-Only SOS silently (${hopCount} hop)',
      );
      return;
    }

    final resolvedPubKey = senderPublicKeyBase64.isNotEmpty
        ? senderPublicKeyBase64
        : (existingPeer?.publicKeyBase64 ?? '');
    final prev = _activeSosAlerts[senderUsername];
    final wasAlreadyMuted = prev != null && prev.alertId == alertId && prev.isMuted;

    final alert = SosAlertInfo(
      alertId: alertId,
      senderUsername: senderUsername,
      senderDisplayName:
          senderDisplayName.isNotEmpty ? senderDisplayName : senderUsername,
      senderPublicKeyBase64: resolvedPubKey,
      senderAvatarBase64: senderAvatarBase64,
      lat: lat,
      lng: lng,
      accuracy: accuracy,
      altitude: altitude,
      batteryPercent: batteryPercent,
      timestampMs: timestampMs,
      viaPath: viaPath,
      hopCount: hopCount,
      sosScope: sosScope,
      targetFriendIds: targetFriendIds,
      isMuted: wasAlreadyMuted,
      isSelf: false,
    );
    _activeSosAlerts[senderUsername] = alert;

    if (lat != 0.0 || lng != 0.0) {
      await _recordPeerGpsPin(
        self: self,
        senderUsername: senderUsername,
        senderDisplayName: senderDisplayName,
        senderPublicKeyBase64: resolvedPubKey,
        senderAvatarBase64: senderAvatarBase64,
        lat: lat,
        lng: lng,
        accuracy: accuracy,
        altitude: altitude,
        timestampMs: timestampMs,
        hopCount: hopCount,
        isSos: true,
        batteryPercent: batteryPercent,
      );
    }

    final scopeLabel = sosScope == SosScope.publicAll ? 'PUBLIC SOS' : 'FRIEND SOS';
    _appendEvent(
      '🚨 $scopeLabel from @$senderUsername ($batteryPercent% bat, ${hopCount} hop)',
    );
    if (!wasAlreadyMuted) {
      onSosAlertReceived?.call(alert);
    }
    notifyListeners();
  }

  void _handleIncomingSosStop(String senderUsername) {
    if (senderUsername.isEmpty) return;
    final removed = _activeSosAlerts.remove(senderUsername);
    final pin = _radarPeerPins[senderUsername];
    if (pin != null) {
      _radarPeerPins[senderUsername] = pin.copyWith(isSos: false);
    }
    if (removed != null) {
      _appendEvent('SOS cleared by @$senderUsername');
      onSosStopReceived?.call(senderUsername);
      notifyListeners();
    }
  }

  void muteSosAlert(String senderUsername) {
    final norm = senderUsername.trim().toLowerCase();
    final cur = _activeSosAlerts[norm];
    if (cur != null) {
      _activeSosAlerts[norm] = cur.copyWith(isMuted: true);
      notifyListeners();
    }
  }

  void muteAllSosAlarms() {
    for (final entry in _activeSosAlerts.entries.toList()) {
      _activeSosAlerts[entry.key] = entry.value.copyWith(isMuted: true);
    }
    notifyListeners();
  }

  void _appendEvent(String msg) {
    final ts = TimeOfDayHelper.formatNow();
    _events.insert(0, '$ts  $msg');
    if (_events.length > 60) {
      _events.removeLast();
    }
  }
}

class TimeOfDayHelper {
  static String formatNow() {
    final dt = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }
}
