import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/crypto/crypto_service.dart';
import '../core/db/local_database.dart';
import '../core/media/image_compression_service.dart';
import '../models/mesh_models.dart';
import 'mesh_router.dart';
import 'platform_bridge.dart';
import 'voice_call_engine.dart';

class _SocketSession {
  final String linkId;
  final Socket socket;
  final String remoteIp;

  _SocketSession({
    required this.linkId,
    required this.socket,
    required this.remoteIp,
  });
}

class WifiMeshEngine extends ChangeNotifier {
  static const int meshTcpPort = 48210;
  static const int meshUdpPort = 48211;
  static const String multicastGroup = '239.255.77.77';
  static const String mdnsServiceType = '_meshchat._tcp';

  final LocalDatabase db;
  final VoiceCallEngine voiceCallEngine;
  final MeshRouter _router = MeshRouter();

  ServerSocket? _serverSocket;
  RawDatagramSocket? _udpSocket;
  BonsoirBroadcast? _bonsoirBroadcast;
  BonsoirDiscovery? _bonsoirDiscovery;
  StreamSubscription<Map<dynamic, dynamic>>? _p2pEventSub;
  Timer? _beaconTimer;

  final Map<String, _SocketSession> _activeSockets = {};
  final Map<String, DiscoveredServicePeer> _discoveredPeers = {};
  final List<String> _events = [];

  LocalAccount? _account;
  UserMeshSettings _settings = const UserMeshSettings();
  String? _activeChatPeerId;
  bool _isRunning = false;
  bool _isAppForeground = true;
  int _packetsRelayed = 0;
  String? _localIp;
  String _statusBanner = 'Wi-Fi Mesh Idle';

  Function(String peerUsername)? onMessagesUpdated;
  Function()? onPeersUpdated;

  WifiMeshEngine({required this.db, required this.voiceCallEngine});

  bool get isRunning => _isRunning;
  int get packetsRelayed => _packetsRelayed;
  String? get localIp => _localIp;
  String get statusBanner => _statusBanner;
  List<DiscoveredServicePeer> get discoveredPeers =>
      _discoveredPeers.values.toList()
        ..sort((a, b) => b.lastSeenMs.compareTo(a.lastSeenMs));
  List<MeshRouteEntry> get activeRoutes => _router.allRoutes;
  List<String> get recentEvents => List.unmodifiable(_events);

  void setActiveChatPeer(String? username) {
    _activeChatPeerId = username;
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

    if (account == null) {
      await stopMesh();
      return;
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
    } else if (prevAccount?.displayName != account.displayName) {
      await _broadcastHelloToAll();
    }

    if (Platform.isAndroid) {
      if (settings.backgroundRunningEnabled) {
        await PlatformBridge.startForegroundMesh(
          peerCount: _router.directLinks.length,
          relayedCount: _packetsRelayed,
          extenderOn: settings.meshExtenderEnabled,
        );
      } else {
        await PlatformBridge.stopForegroundMesh();
      }
    }
  }

  Future<void> _startMesh(LocalAccount account) async {
    _isRunning = true;
    _localIp = await _findLocalWifiIp();
    _statusBanner = Platform.isAndroid
        ? 'Android Wi-Fi Direct + mDNS Mesh Active'
        : 'Desktop Wi-Fi mDNS + UDP Multicast Mesh Active';

    await _startTcpServer();
    await _startUdpBeaconListener();
    await _startMdns(account);

    if (Platform.isAndroid) {
      await PlatformBridge.acquireMulticastLock();
      await PlatformBridge.initWifiP2p();
      final fp = await CryptoService.fingerprintOf(account.publicKeyBase64);
      await PlatformBridge.advertiseDnsSd(
        username: account.username,
        displayName: account.displayName,
        fingerprint: fp,
        port: meshTcpPort,
      );
      await PlatformBridge.discoverDnsSd();
      _p2pEventSub?.cancel();
      _p2pEventSub = PlatformBridge.wifiEventsStream().listen(_onAndroidP2pEvent);
    }

    _beaconTimer?.cancel();
    _beaconTimer = Timer.periodic(const Duration(seconds: 6), (_) async {
      await _sendUdpPresenceBeacon();
      if (Platform.isAndroid) {
        await PlatformBridge.discoverDnsSd();
      }
    });
    await _sendUdpPresenceBeacon();

    _appendEvent('Mesh Node started (@${account.username}) • $_localIp');
    notifyListeners();
  }

  Future<void> stopMesh() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    await _p2pEventSub?.cancel();
    _p2pEventSub = null;

    try {
      await _bonsoirBroadcast?.stop();
    } catch (_) {}
    try {
      await _bonsoirDiscovery?.stop();
    } catch (_) {}
    _bonsoirBroadcast = null;
    _bonsoirDiscovery = null;

    for (final session in _activeSockets.values) {
      try {
        session.socket.destroy();
      } catch (_) {}
    }
    _activeSockets.clear();
    _discoveredPeers.clear();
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
      await PlatformBridge.releaseMulticastLock();
      await PlatformBridge.stopWifiP2p();
      await PlatformBridge.stopForegroundMesh();
    }

    if (_account != null) {
      await db.markAllPeersOffline(_account!.username);
      onPeersUpdated?.call();
    }

    _isRunning = false;
    _statusBanner = 'Wi-Fi Mesh Stopped';
    notifyListeners();
  }

  Future<void> manualScanBurst() async {
    if (_account == null) return;
    _localIp = await _findLocalWifiIp();
    await _sendUdpPresenceBeacon();
    if (Platform.isAndroid) {
      await PlatformBridge.discoverDnsSd();
    }
    _appendEvent('Manual Wi-Fi Direct DNS-SD + mDNS scan triggered');
    notifyListeners();
  }

  Future<void> connectToDiscoveredPeer(String address, {int port = meshTcpPort}) async {
    if (address.contains('.') && address.split('.').length == 4) {
      await _connectTcp(address, port);
    } else if (Platform.isAndroid) {
      await PlatformBridge.connectP2pPeer(address);
      _appendEvent('Initiated Wi-Fi Direct P2P group ($address)');
    }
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
      if (username.isEmpty || username == self.username) return;

      _discoveredPeers[addr] = DiscoveredServicePeer(
        address: addr,
        username: username,
        displayName: displayName,
        keyFingerprint: fp,
        transportLabel: 'Wi-Fi Direct DNS-SD',
        tcpPort: port,
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _upsertPeerReachability(
        username: username,
        displayName: displayName,
        publicKey: '',
        reachability: PeerReachability.directWifi,
        hopCount: 1,
        deviceAddress: addr,
      );
      _appendEvent('DNS-SD discovered $displayName (@$username) pre-connect');
      notifyListeners();
    } else if (kind == 'p2pConnected') {
      final isGo = event['isGroupOwner'] as bool? ?? false;
      final goIp = event['groupOwnerIp'] as String? ?? '';
      if (!isGo && goIp.isNotEmpty) {
        await _connectTcp(goIp, meshTcpPort);
      }
    }
  }

  Future<void> _startMdns(LocalAccount account) async {
    final fp = await CryptoService.fingerprintOf(account.publicKeyBase64);
    try {
      final service = BonsoirService(
        name: 'MeshChat-${account.username}',
        type: mdnsServiceType,
        port: meshTcpPort,
        attributes: {
          'u': account.username,
          'n': account.displayName,
          'k': fp,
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
                  username != account.username) {
                _discoveredPeers[host] = DiscoveredServicePeer(
                  address: host,
                  username: username,
                  displayName: displayName,
                  keyFingerprint: attrs['k'] ?? '',
                  transportLabel: 'mDNS / Hotspot LAN',
                  tcpPort: resolved?.port ?? meshTcpPort,
                  lastSeenMs: DateTime.now().millisecondsSinceEpoch,
                );
                notifyListeners();
                _connectTcp(host, resolved?.port ?? meshTcpPort);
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
    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        meshUdpPort,
        reuseAddress: true,
      );
      sock.broadcastEnabled = true;
      try {
        sock.joinMulticast(InternetAddress(multicastGroup));
      } catch (_) {}
      _udpSocket = sock;
      sock.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final dg = sock.receive();
          if (dg == null) return;
          final msg = utf8.decode(dg.data, allowMalformed: true);
          final senderIp = dg.address.address;
          if (senderIp == _localIp) return;
          final self = _account;
          if (self == null) return;

          if (msg.startsWith('MESHCHAT_BEACON|')) {
            final parts = msg.split('|');
            if (parts.length >= 3) {
              final username = parts[1];
              final displayName = parts[2];
              if (username.isNotEmpty && username != self.username) {
                _discoveredPeers[senderIp] = DiscoveredServicePeer(
                  address: senderIp,
                  username: username,
                  displayName: displayName,
                  keyFingerprint: '',
                  transportLabel: 'Hotspot UDP LAN',
                  tcpPort: meshTcpPort,
                  lastSeenMs: DateTime.now().millisecondsSinceEpoch,
                );
                notifyListeners();
                _connectTcp(senderIp, meshTcpPort);
              }
            }
          }
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  Future<void> _sendUdpPresenceBeacon() async {
    final account = _account;
    final sock = _udpSocket;
    if (account == null || sock == null) return;
    final payload =
        utf8.encode('MESHCHAT_BEACON|${account.username}|${account.displayName}');

    final targets = <String>{
      multicastGroup,
      '192.168.43.255', // Android Hotspot
      '192.168.49.255', // Wi-Fi Direct
      '192.168.137.255', // Windows Mobile Hotspot
      '255.255.255.255',
    };
    if (_localIp != null && _localIp!.contains('.')) {
      final prefix = _localIp!.substring(0, _localIp!.lastIndexOf('.'));
      targets.add('$prefix.255');
    }

    for (final host in targets) {
      try {
        sock.send(payload, InternetAddress(host), meshUdpPort);
      } catch (_) {}
    }
  }

  Future<void> _startTcpServer() async {
    try {
      _serverSocket = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        meshTcpPort,
        shared: true,
      );
      _serverSocket!.listen(_handleSocket, onError: (_) {});
    } catch (e) {
      _appendEvent('TCP bind warning: $e');
    }
  }

  Future<void> _connectTcp(String host, int port) async {
    if (_activeSockets.values.any((s) => s.remoteIp == host)) return;
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 4),
      );
      _handleSocket(socket);
    } catch (_) {}
  }

  void _handleSocket(Socket socket) {
    final remoteIp = socket.remoteAddress.address;
    final linkId = '$remoteIp:${socket.remotePort}';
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
      (chunk) async {
        buffer.add(chunk);
        while (true) {
          final bytes = buffer.toBytes();
          if (expectedLength == null) {
            if (bytes.length < 4) break;
            expectedLength = ByteData.sublistView(
              Uint8List.fromList(bytes.sublist(0, 4)),
            ).getInt32(0, Endian.big);
            if (expectedLength! <= 0 ||
                expectedLength! > MeshPacket.maxFrameBytes) {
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
              await _processIncomingPacket(linkId, packet);
            }
          }
        }
      },
      onDone: () => _onSocketClosed(linkId),
      onError: (_) => _onSocketClosed(linkId),
      cancelOnError: true,
    );
  }

  Future<void> _onSocketClosed(String linkId) async {
    _activeSockets.remove(linkId);
    final updatedRoutes = _router.unregisterLink(linkId);
    await _syncRoutesToDb(updatedRoutes);
    notifyListeners();
  }

  Future<void> _sendHelloToLink(String linkId) async {
    final self = _account;
    if (self == null) return;
    final hello = _router.buildHelloPacket(
      localUsername: self.username,
      localDisplayName: self.displayName,
      localPublicKey: self.publicKeyBase64,
      localIp: _localIp,
      hopLimit: _settings.hopLimit,
    );
    _sendFrame(linkId, hello.toJsonBytes());
  }

  Future<void> _broadcastHelloToAll() async {
    for (final linkId in _activeSockets.keys.toList()) {
      await _sendHelloToLink(linkId);
    }
  }

  void _sendFrame(String linkId, List<int> payload) {
    final session = _activeSockets[linkId];
    if (session == null) return;
    final header = Uint8List(4);
    ByteData.sublistView(header).setInt32(0, payload.length, Endian.big);
    try {
      session.socket.add(header);
      session.socket.add(payload);
    } catch (_) {}
  }

  Future<void> _processIncomingPacket(String fromLinkId, MeshPacket packet) async {
    final self = _account;
    if (self == null) return;

    var canRelay = true;
    if (Platform.isAndroid) {
      final telem = await PlatformBridge.getBatteryTelemetry();
      final pct = telem['batteryPercent'] as int? ?? 100;
      final charging = telem['isCharging'] as bool? ?? false;
      canRelay = charging || pct >= _settings.autoPauseBatteryPercent;
    }

    final decision = _router.handleIncomingPacket(
      fromLinkId: fromLinkId,
      packet: packet,
      localUsername: self.username,
      meshExtenderEnabled: _settings.meshExtenderEnabled,
      canRelayForBattery: canRelay,
      maxConfiguredHops: _settings.hopLimit,
    );

    if (decision is HelloProcessedDecision) {
      await _syncRoutesToDb(decision.activeRoutes);
      if (decision.topologyChanged) {
        _appendEvent('Routes updated (${decision.activeRoutes.length} reachable)');
        await _broadcastHelloToAll();
        for (final buffered in _router.drainStoreAndForwardForNewLink(fromLinkId)) {
          _sendFrame(fromLinkId, buffered.toJsonBytes());
        }
        await _flushPendingOutbox();
      }
    } else if (decision is DeliverToLocalDecision) {
      await _handleLocalDelivery(self, decision.packet, fromLinkId);
    } else if (decision is ForwardPacketDecision) {
      final bytes = decision.forwardedPacket.toJsonBytes();
      for (final targetLink in decision.targetLinkIds) {
        _sendFrame(targetLink, bytes);
      }
      _packetsRelayed++;
      _appendEvent(
        'Relay: @${packet.senderId} -> @${packet.receiverId} (HopCount=${decision.forwardedPacket.hopCount})',
      );
    } else if (decision is RelayBlockedDecision) {
      _appendEvent('Relay skipped: ${decision.reason}');
    }
    notifyListeners();
  }

  Future<void> _handleLocalDelivery(
    LocalAccount self,
    MeshPacket packet,
    String fromLinkId,
  ) async {
    if (packet.type == MeshPacketType.ack) {
      await db.updateMessageDelivery(
        messageId: packet.ackForPacketId,
        status: DeliveryStatus.delivered,
        hopCount: packet.hopsTraversed,
        viaPath: packet.visitedNodes.join(' -> '),
      );
      onMessagesUpdated?.call(packet.senderId);
      _appendEvent('Delivery ACK from @${packet.senderId}');
      return;
    }

    if (packet.type == MeshPacketType.text ||
        packet.type == MeshPacketType.image) {
      String body = '[Encrypted message could not be verified]';
      String? mediaPath;
      try {
        final clear = await CryptoService.decryptFromPeer(
          cipherTextBase64: packet.encryptedPayload,
          ivBase64: packet.iv,
          receiverPrivateKeyJson: self.privateKeyJson,
          senderPublicKeyBase64: packet.senderPublicKey,
        );
        if (packet.type == MeshPacketType.image) {
          final bytes = base64Decode(clear);
          mediaPath = await ImageCompressionService.saveIncomingBytes(
            messageId: packet.packetId,
            bytes: bytes,
          );
          body = 'Photo';
        } else {
          body = clear;
        }
      } catch (_) {}

      final msg = ChatMessage(
        id: packet.packetId,
        ownerUsername: self.username,
        peerUsername: packet.senderId,
        senderId: packet.senderId,
        receiverId: self.username,
        content: body,
        kind: packet.type == MeshPacketType.image
            ? MessageKind.image
            : MessageKind.text,
        mediaLocalPath: mediaPath,
        timestamp: packet.timestamp,
        isOutgoing: false,
        status: DeliveryStatus.delivered,
        hopCount: packet.hopsTraversed,
        viaPath: packet.visitedNodes.join(' -> '),
      );
      await db.insertMessage(msg);

      final existingPeer = await db.getPeer(self.username, packet.senderId);
      final unread = _activeChatPeerId == packet.senderId
          ? 0
          : (existingPeer?.unreadCount ?? 0) + 1;

      await db.upsertPeer(
        PeerContact(
          ownerUsername: self.username,
          username: packet.senderId,
          displayName: packet.senderName,
          publicKeyBase64: packet.senderPublicKey,
          isFriend: true,
          reachability: packet.hopsTraversed > 1
              ? PeerReachability.meshRelay
              : PeerReachability.directWifi,
          hopCount: packet.hopsTraversed,
          viaPeerName: packet.visitedNodes.length > 1
              ? packet.visitedNodes[packet.visitedNodes.length - 1]
              : null,
          lastIpAddress: packet.senderIp ?? existingPeer?.lastIpAddress,
          lastMessagePreview: body,
          lastSeenMs: packet.timestamp,
          unreadCount: unread,
        ),
      );

      _sendAck(self, packet, fromLinkId);
      onMessagesUpdated?.call(packet.senderId);
      onPeersUpdated?.call();
    } else if (packet.type == MeshPacketType.callOffer) {
      final peerIp = packet.senderIp ??
          _activeSockets[fromLinkId]?.remoteIp ??
          _router.getRoute(packet.senderId)?.ipAddress;
      voiceCallEngine.setIncomingRinging(
        callId: packet.packetId,
        peerUsername: packet.senderId,
        peerDisplayName: packet.senderName,
        peerIp: peerIp,
        peerUdpPort: packet.voiceUdpPort,
      );
    } else if (packet.type == MeshPacketType.callAccept) {
      final peerIp = packet.senderIp ??
          _activeSockets[fromLinkId]?.remoteIp ??
          _router.getRoute(packet.senderId)?.ipAddress;
      await voiceCallEngine.startActiveCall(
        remoteIp: peerIp,
        remotePort: packet.voiceUdpPort,
      );
    } else if (packet.type == MeshPacketType.callDecline ||
        packet.type == MeshPacketType.callEnd) {
      await voiceCallEngine.endCall('Call ended by @${packet.senderId}');
    }
  }

  void _sendAck(LocalAccount self, MeshPacket original, String fromLinkId) {
    final ack = MeshPacket(
      type: MeshPacketType.ack,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      receiverId: original.senderId,
      hopCount: _settings.hopLimit,
      maxHops: _settings.hopLimit,
      visitedNodes: [self.username],
      ackForPacketId: original.packetId,
    );
    _router.markPacketSeenLocally(ack.packetId);
    final targets = _router.resolveOutboundLinks(targetPeerId: original.senderId);
    final links = targets.isNotEmpty ? targets : [fromLinkId];
    for (final link in links) {
      _sendFrame(link, ack.toJsonBytes());
    }
  }

  Future<void> sendTextMessage(String targetPeerId, String plaintext) async {
    await _sendEncrypted(
      targetPeerId: targetPeerId,
      kind: MessageKind.text,
      displayContent: plaintext,
      rawPayload: plaintext,
    );
  }

  Future<void> sendImageMessage(String targetPeerId, String sourcePath) async {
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
    );
  }

  Future<void> _sendEncrypted({
    required String targetPeerId,
    required MessageKind kind,
    required String displayContent,
    required String rawPayload,
    String? mediaLocalPath,
    String? forcedId,
  }) async {
    final self = _account;
    if (self == null) return;
    final id = forcedId ?? const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final peer = await db.getPeer(self.username, targetPeerId);
    final route = _router.getRoute(targetPeerId);
    final targetPubKey = (route?.publicKeyBase64.isNotEmpty == true)
        ? route!.publicKeyBase64
        : (peer?.publicKeyBase64 ?? '');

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
    );
    await db.insertMessage(msg);
    await db.upsertPeer(
      PeerContact(
        ownerUsername: self.username,
        username: targetPeerId,
        displayName: peer?.displayName ?? route?.displayName ?? targetPeerId,
        publicKeyBase64: targetPubKey,
        isFriend: true,
        reachability: peer?.reachability ?? PeerReachability.offline,
        hopCount: route?.hopCount ?? 0,
        viaPeerName: route?.viaNodeName,
        lastIpAddress: peer?.lastIpAddress ?? route?.ipAddress,
        lastMessagePreview: displayContent,
        lastSeenMs: now,
      ),
    );
    onMessagesUpdated?.call(targetPeerId);
    onPeersUpdated?.call();

    if (targetPubKey.isEmpty) return;
    final links = _router.resolveOutboundLinks(targetPeerId: targetPeerId);
    if (links.isEmpty) return;

    await _transmitPacket(
      self: self,
      targetPeerId: targetPeerId,
      targetPubKey: targetPubKey,
      messageId: id,
      type: kind == MessageKind.image ? MeshPacketType.image : MeshPacketType.text,
      rawPayload: rawPayload,
      timestamp: now,
      links: links,
      viaPath: route?.viaNodeName ?? '',
      hopCount: route?.hopCount ?? 1,
    );
  }

  Future<void> _transmitPacket({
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
  }) async {
    final encrypted = await CryptoService.encryptForPeer(
      plaintext: rawPayload,
      senderPrivateKeyJson: self.privateKeyJson,
      receiverPublicKeyBase64: targetPubKey,
    );
    final packet = MeshPacket(
      packetId: messageId,
      type: type,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      receiverId: targetPeerId,
      hopCount: _settings.hopLimit,
      maxHops: _settings.hopLimit,
      visitedNodes: [self.username],
      encryptedPayload: encrypted.cipherTextBase64,
      iv: encrypted.ivBase64,
      senderIp: _localIp,
      timestamp: timestamp,
    );
    _router.markPacketSeenLocally(packet.packetId);
    final bytes = packet.toJsonBytes();
    for (final link in links) {
      _sendFrame(link, bytes);
    }
    await db.updateMessageDelivery(
      messageId: messageId,
      status: DeliveryStatus.sent,
      hopCount: hopCount,
      viaPath: viaPath,
    );
    onMessagesUpdated?.call(targetPeerId);
  }

  Future<void> _flushPendingOutbox() async {
    final self = _account;
    if (self == null) return;
    for (final route in _router.allRoutes) {
      if (route.publicKeyBase64.isEmpty) continue;
      final pending = await db.getPendingMessagesForPeer(self.username, route.peerId);
      final links = _router.resolveOutboundLinks(targetPeerId: route.peerId);
      if (links.isEmpty) continue;

      for (final msg in pending) {
        var payload = msg.content;
        if (msg.kind == MessageKind.image && msg.mediaLocalPath != null) {
          final file = File(msg.mediaLocalPath!);
          if (!await file.exists()) continue;
          payload = base64Encode(await file.readAsBytes());
        }
        await _transmitPacket(
          self: self,
          targetPeerId: route.peerId,
          targetPubKey: route.publicKeyBase64,
          messageId: msg.id,
          type: msg.kind == MessageKind.image
              ? MeshPacketType.image
              : MeshPacketType.text,
          rawPayload: payload,
          timestamp: msg.timestamp,
          links: links,
          viaPath: route.viaNodeName ?? '',
          hopCount: route.hopCount,
        );
      }
    }
  }

  Future<void> startVoiceCall(PeerContact peer) async {
    final self = _account;
    if (self == null) return;
    final port = await voiceCallEngine.ensureSocketBound();
    final callId = const Uuid().v4();
    final route = _router.getRoute(peer.username);
    final peerIp = route?.ipAddress ?? peer.lastIpAddress;

    voiceCallEngine.setOutgoingRinging(
      callId: callId,
      peerUsername: peer.username,
      peerDisplayName: peer.displayName,
      peerIp: peerIp,
    );

    final offer = MeshPacket(
      packetId: callId,
      type: MeshPacketType.callOffer,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      receiverId: peer.username,
      hopCount: _settings.hopLimit,
      maxHops: _settings.hopLimit,
      visitedNodes: [self.username],
      senderIp: _localIp,
      voiceUdpPort: port,
    );
    _router.markPacketSeenLocally(offer.packetId);
    final bytes = offer.toJsonBytes();
    for (final link in _router.resolveOutboundLinks(targetPeerId: peer.username)) {
      _sendFrame(link, bytes);
    }
  }

  Future<void> acceptIncomingCall() async {
    final self = _account;
    final call = voiceCallEngine.state;
    if (self == null || call.phase != VoiceCallPhase.incomingRinging) return;

    final port = await voiceCallEngine.ensureSocketBound();
    await voiceCallEngine.startActiveCall(
      remoteIp: call.peerIp,
      remotePort: call.peerUdpPort,
    );

    final accept = MeshPacket(
      type: MeshPacketType.callAccept,
      senderId: self.username,
      senderName: self.displayName,
      senderPublicKey: self.publicKeyBase64,
      receiverId: call.peerUsername,
      hopCount: _settings.hopLimit,
      maxHops: _settings.hopLimit,
      visitedNodes: [self.username],
      senderIp: _localIp,
      voiceUdpPort: port,
    );
    _router.markPacketSeenLocally(accept.packetId);
    final bytes = accept.toJsonBytes();
    for (final link in _router.resolveOutboundLinks(targetPeerId: call.peerUsername)) {
      _sendFrame(link, bytes);
    }
  }

  Future<void> declineOrEndCall() async {
    final self = _account;
    final call = voiceCallEngine.state;
    if (self != null && call.peerUsername.isNotEmpty) {
      final type = call.phase == VoiceCallPhase.incomingRinging
          ? MeshPacketType.callDecline
          : MeshPacketType.callEnd;
      final pkt = MeshPacket(
        type: type,
        senderId: self.username,
        senderName: self.displayName,
        senderPublicKey: self.publicKeyBase64,
        receiverId: call.peerUsername,
        hopCount: _settings.hopLimit,
        maxHops: _settings.hopLimit,
        visitedNodes: [self.username],
      );
      _router.markPacketSeenLocally(pkt.packetId);
      final bytes = pkt.toJsonBytes();
      for (final link in _router.resolveOutboundLinks(targetPeerId: call.peerUsername)) {
        _sendFrame(link, bytes);
      }
    }
    await voiceCallEngine.endCall();
  }

  Future<void> _syncRoutesToDb(List<MeshRouteEntry> routes) async {
    final self = _account;
    if (self == null) return;
    final byId = {for (final r in routes) r.peerId: r};
    final existing = await db.getPeers(self.username);
    final existingMap = {for (final p in existing) p.username: p};

    for (final peer in existing) {
      final route = byId[peer.username];
      if (route == null && peer.reachability != PeerReachability.offline) {
        await db.upsertPeer(
          PeerContact(
            ownerUsername: self.username,
            username: peer.username,
            displayName: peer.displayName,
            publicKeyBase64: peer.publicKeyBase64,
            isFriend: peer.isFriend,
            reachability: PeerReachability.offline,
            hopCount: 0,
            lastIpAddress: peer.lastIpAddress,
            deviceAddress: peer.deviceAddress,
            lastMessagePreview: peer.lastMessagePreview,
            lastSeenMs: peer.lastSeenMs,
            unreadCount: peer.unreadCount,
          ),
        );
      }
    }

    for (final route in routes) {
      if (route.peerId == self.username) continue;
      final prev = existingMap[route.peerId];
      await db.upsertPeer(
        PeerContact(
          ownerUsername: self.username,
          username: route.peerId,
          displayName: route.displayName,
          publicKeyBase64: route.publicKeyBase64,
          isFriend: prev?.isFriend ?? false,
          reachability: route.isDirect
              ? PeerReachability.directWifi
              : PeerReachability.meshRelay,
          hopCount: route.hopCount,
          viaPeerName: route.viaNodeName,
          lastIpAddress: route.ipAddress ?? prev?.lastIpAddress,
          deviceAddress: prev?.deviceAddress,
          lastMessagePreview: prev?.lastMessagePreview ?? '',
          lastSeenMs: DateTime.now().millisecondsSinceEpoch,
          unreadCount: prev?.unreadCount ?? 0,
        ),
      );
    }
    onPeersUpdated?.call();
  }

  Future<void> _upsertPeerReachability({
    required String username,
    required String displayName,
    required String publicKey,
    required PeerReachability reachability,
    required int hopCount,
    String? deviceAddress,
  }) async {
    final self = _account;
    if (self == null) return;
    final prev = await db.getPeer(self.username, username);
    await db.upsertPeer(
      PeerContact(
        ownerUsername: self.username,
        username: username,
        displayName: displayName,
        publicKeyBase64: publicKey.isEmpty ? (prev?.publicKeyBase64 ?? '') : publicKey,
        isFriend: prev?.isFriend ?? false,
        reachability: reachability,
        hopCount: hopCount,
        viaPeerName: prev?.viaPeerName,
        lastIpAddress: prev?.lastIpAddress,
        deviceAddress: deviceAddress ?? prev?.deviceAddress,
        lastMessagePreview: prev?.lastMessagePreview ?? '',
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
        unreadCount: prev?.unreadCount ?? 0,
      ),
    );
    onPeersUpdated?.call();
  }

  Future<String?> _findLocalWifiIp() async {
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final iface in ifaces) {
        if (iface.name.toLowerCase().contains('lo')) continue;
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) return addr.address;
        }
      }
    } catch (_) {}
    return null;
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
