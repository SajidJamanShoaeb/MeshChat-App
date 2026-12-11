import 'dart:convert';
import 'package:uuid/uuid.dart';

enum AppThemeOption { system, light, dark }

enum PeerReachability { offline, directWifi, meshRelay }

enum MessageKind { text, image, video }

enum DeliveryStatus { pending, sent, delivered }

enum MeshPacketType {
  hello,
  presence,
  heartbeat,
  peerOffline,
  text,
  image,
  videoStart,
  videoChunk,
  groupCreate,
  groupMsg,
  deleteMsg,
  ack,
  callOffer,
  callAccept,
  callDecline,
  callEnd,
  voicePcm,
}

enum VoiceCallPhase { idle, outgoingRinging, incomingRinging, active }

class LocalAccount {
  final String username;
  final String displayName;
  final String passwordHash;
  final String passwordSalt;
  final String publicKeyBase64;
  final String privateKeyJson;
  final String avatarBase64;
  final int createdAt;

  const LocalAccount({
    required this.username,
    required this.displayName,
    required this.passwordHash,
    required this.passwordSalt,
    required this.publicKeyBase64,
    required this.privateKeyJson,
    this.avatarBase64 = '',
    required this.createdAt,
  });

  LocalAccount copyWith({
    String? displayName,
    String? avatarBase64,
  }) {
    return LocalAccount(
      username: username,
      displayName: displayName ?? this.displayName,
      passwordHash: passwordHash,
      passwordSalt: passwordSalt,
      publicKeyBase64: publicKeyBase64,
      privateKeyJson: privateKeyJson,
      avatarBase64: avatarBase64 ?? this.avatarBase64,
      createdAt: createdAt,
    );
  }

  Map<String, Object?> toDb() => {
        'username': username,
        'display_name': displayName,
        'password_hash': passwordHash,
        'password_salt': passwordSalt,
        'public_key': publicKeyBase64,
        'private_key': privateKeyJson,
        'avatar_base64': avatarBase64,
        'created_at': createdAt,
      };

  factory LocalAccount.fromDb(Map<String, Object?> map) => LocalAccount(
        username: map['username'] as String,
        displayName: map['display_name'] as String,
        passwordHash: map['password_hash'] as String,
        passwordSalt: map['password_salt'] as String,
        publicKeyBase64: map['public_key'] as String,
        privateKeyJson: map['private_key'] as String,
        avatarBase64: (map['avatar_base64'] as String?) ?? '',
        createdAt: map['created_at'] as int,
      );
}

class PeerContact {
  final String ownerUsername;
  final String username;
  final String displayName;
  final String publicKeyBase64;
  final String avatarBase64;
  final bool isFriend;
  final PeerReachability reachability;
  final int hopCount;
  final String? viaPeerName;
  final String? wifiIp;
  final String? bleDeviceId;
  final String? lastIpAddress;
  final String? deviceAddress;
  final String lastMessagePreview;
  final int lastSeenMs;
  final int unreadCount;

  const PeerContact({
    required this.ownerUsername,
    required this.username,
    required this.displayName,
    required this.publicKeyBase64,
    this.avatarBase64 = '',
    required this.isFriend,
    required this.reachability,
    required this.hopCount,
    this.viaPeerName,
    this.wifiIp,
    this.bleDeviceId,
    this.lastIpAddress,
    this.deviceAddress,
    this.lastMessagePreview = '',
    required this.lastSeenMs,
    this.unreadCount = 0,
  });

  String? get effectiveWifiIp {
    if (wifiIp != null && wifiIp!.isNotEmpty) return wifiIp;
    if (lastIpAddress != null && lastIpAddress!.isNotEmpty) return lastIpAddress;
    return null;
  }

  String? get effectiveBleDeviceId {
    if (bleDeviceId != null && bleDeviceId!.isNotEmpty) return bleDeviceId;
    if (deviceAddress != null && deviceAddress!.startsWith('ble:')) {
      final raw = deviceAddress!.substring(4);
      if (raw.isNotEmpty) return raw;
    }
    return null;
  }

  DateTime get lastSeen => DateTime.fromMillisecondsSinceEpoch(lastSeenMs);

  bool get isOnline => reachability != PeerReachability.offline;

  bool get isActiveOnline => reachability != PeerReachability.offline;

  PeerContact copyWith({
    String? displayName,
    String? publicKeyBase64,
    String? avatarBase64,
    bool? isFriend,
    PeerReachability? reachability,
    int? hopCount,
    String? viaPeerName,
    bool clearViaPeerName = false,
    String? wifiIp,
    bool clearWifiIp = false,
    String? bleDeviceId,
    bool clearBleDeviceId = false,
    String? lastIpAddress,
    String? deviceAddress,
    bool clearDeviceAddress = false,
    String? lastMessagePreview,
    int? lastSeenMs,
    int? unreadCount,
  }) {
    final nextWifi = clearWifiIp ? null : (wifiIp ?? this.wifiIp);
    final nextLastIp =
        clearWifiIp ? null : (lastIpAddress ?? nextWifi ?? this.lastIpAddress);
    final nextBle = clearBleDeviceId ? null : (bleDeviceId ?? this.bleDeviceId);
    final nextDevAddr =
        clearDeviceAddress ? null : (deviceAddress ?? this.deviceAddress);
    return PeerContact(
      ownerUsername: ownerUsername,
      username: username,
      displayName: displayName ?? this.displayName,
      publicKeyBase64: publicKeyBase64 ?? this.publicKeyBase64,
      avatarBase64: avatarBase64 ?? this.avatarBase64,
      isFriend: isFriend ?? this.isFriend,
      reachability: reachability ?? this.reachability,
      hopCount: hopCount ?? this.hopCount,
      viaPeerName: clearViaPeerName ? null : (viaPeerName ?? this.viaPeerName),
      wifiIp: nextWifi,
      bleDeviceId: nextBle,
      lastIpAddress: nextLastIp,
      deviceAddress: nextDevAddr,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastSeenMs: lastSeenMs ?? this.lastSeenMs,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }

  Map<String, Object?> toDb() {
    final resolvedWifi = effectiveWifiIp;
    final resolvedBle = effectiveBleDeviceId;
    return {
      'owner_username': ownerUsername,
      'username': username,
      'display_name': displayName,
      'public_key': publicKeyBase64,
      'avatar_base64': avatarBase64,
      'is_friend': isFriend ? 1 : 0,
      'reachability': reachability.name,
      'hop_count': hopCount,
      'via_peer_name': viaPeerName,
      'wifi_ip': resolvedWifi,
      'ble_device_id': resolvedBle,
      'last_ip': resolvedWifi,
      'device_address': deviceAddress,
      'last_message_preview': lastMessagePreview,
      'last_seen_ms': lastSeenMs,
      'unread_count': unreadCount,
    };
  }

  factory PeerContact.fromDb(Map<String, Object?> map) {
    final rawWifi = (map['wifi_ip'] as String?) ?? (map['last_ip'] as String?);
    final rawDev = map['device_address'] as String?;
    final rawBle = (map['ble_device_id'] as String?) ??
        ((rawDev != null && rawDev.startsWith('ble:'))
            ? rawDev.substring(4)
            : null);
    return PeerContact(
      ownerUsername: map['owner_username'] as String,
      username: map['username'] as String,
      displayName: map['display_name'] as String,
      publicKeyBase64: (map['public_key'] as String?) ?? '',
      avatarBase64: (map['avatar_base64'] as String?) ?? '',
      isFriend: (map['is_friend'] as int? ?? 0) == 1,
      reachability: PeerReachability.values.firstWhere(
        (e) => e.name == map['reachability'],
        orElse: () => PeerReachability.offline,
      ),
      hopCount: (map['hop_count'] as int?) ?? 0,
      viaPeerName: map['via_peer_name'] as String?,
      wifiIp: rawWifi,
      bleDeviceId: rawBle,
      lastIpAddress: rawWifi,
      deviceAddress: rawDev,
      lastMessagePreview: (map['last_message_preview'] as String?) ?? '',
      lastSeenMs: (map['last_seen_ms'] as int?) ?? 0,
      unreadCount: (map['unread_count'] as int?) ?? 0,
    );
  }
}

class ChatMessage {
  final String id;
  final String ownerUsername;
  final String peerUsername;
  final String senderId;
  final String receiverId;
  final String content;
  final MessageKind kind;
  final String? mediaLocalPath;
  final int timestamp;
  final bool isOutgoing;
  final DeliveryStatus status;
  final int hopCount;
  final String viaPath;

  const ChatMessage({
    required this.id,
    required this.ownerUsername,
    required this.peerUsername,
    required this.senderId,
    required this.receiverId,
    required this.content,
    required this.kind,
    this.mediaLocalPath,
    required this.timestamp,
    required this.isOutgoing,
    required this.status,
    required this.hopCount,
    this.viaPath = '',
  });

  Map<String, Object?> toDb() => {
        'id': id,
        'owner_username': ownerUsername,
        'peer_username': peerUsername,
        'sender_id': senderId,
        'receiver_id': receiverId,
        'content': content,
        'kind': kind.name,
        'media_local_path': mediaLocalPath,
        'timestamp': timestamp,
        'is_outgoing': isOutgoing ? 1 : 0,
        'status': status.name,
        'hop_count': hopCount,
        'via_path': viaPath,
      };

  factory ChatMessage.fromDb(Map<String, Object?> map) => ChatMessage(
        id: map['id'] as String,
        ownerUsername: map['owner_username'] as String,
        peerUsername: map['peer_username'] as String,
        senderId: map['sender_id'] as String,
        receiverId: map['receiver_id'] as String,
        content: map['content'] as String,
        kind: MessageKind.values.firstWhere(
          (e) => e.name == map['kind'],
          orElse: () => MessageKind.text,
        ),
        mediaLocalPath: map['media_local_path'] as String?,
        timestamp: map['timestamp'] as int,
        isOutgoing: (map['is_outgoing'] as int) == 1,
        status: DeliveryStatus.values.firstWhere(
          (e) => e.name == map['status'],
          orElse: () => DeliveryStatus.pending,
        ),
        hopCount: (map['hop_count'] as int?) ?? 1,
        viaPath: (map['via_path'] as String?) ?? '',
      );
}

class MeshGroup {
  final String groupId;
  final String ownerUsername;
  final String groupName;
  final String creatorUsername;
  final List<String> members;
  final String lastMessagePreview;
  final int lastActivityMs;
  final int unreadCount;

  const MeshGroup({
    required this.groupId,
    required this.ownerUsername,
    required this.groupName,
    required this.creatorUsername,
    required this.members,
    this.lastMessagePreview = '',
    required this.lastActivityMs,
    this.unreadCount = 0,
  });

  String get peerKey => 'group:$groupId';

  MeshGroup copyWith({
    String? groupName,
    List<String>? members,
    String? lastMessagePreview,
    int? lastActivityMs,
    int? unreadCount,
  }) {
    return MeshGroup(
      groupId: groupId,
      ownerUsername: ownerUsername,
      groupName: groupName ?? this.groupName,
      creatorUsername: creatorUsername,
      members: members ?? this.members,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastActivityMs: lastActivityMs ?? this.lastActivityMs,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }

  Map<String, Object?> toDb() => {
        'group_id': groupId,
        'owner_username': ownerUsername,
        'group_name': groupName,
        'creator_username': creatorUsername,
        'members_json': jsonEncode(members),
        'last_message_preview': lastMessagePreview,
        'last_activity_ms': lastActivityMs,
        'unread_count': unreadCount,
      };

  factory MeshGroup.fromDb(Map<String, Object?> map) {
    final rawMembers = map['members_json'] as String? ?? '[]';
    List<String> parsedMembers = const [];
    try {
      parsedMembers = (jsonDecode(rawMembers) as List<dynamic>)
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {}
    return MeshGroup(
      groupId: map['group_id'] as String,
      ownerUsername: map['owner_username'] as String,
      groupName: map['group_name'] as String,
      creatorUsername: (map['creator_username'] as String?) ?? '',
      members: parsedMembers,
      lastMessagePreview: (map['last_message_preview'] as String?) ?? '',
      lastActivityMs: (map['last_activity_ms'] as int?) ?? 0,
      unreadCount: (map['unread_count'] as int?) ?? 0,
    );
  }
}

class PendingRelayEntry {
  final String id;
  final String ownerUsername;
  final String targetPeerId;
  final String packetType;
  final String serializedPacketJson;
  final String? mediaLocalPath;
  final int createdAtMs;
  final int expiresAtMs;

  const PendingRelayEntry({
    required this.id,
    required this.ownerUsername,
    required this.targetPeerId,
    required this.packetType,
    required this.serializedPacketJson,
    this.mediaLocalPath,
    required this.createdAtMs,
    required this.expiresAtMs,
  });

  bool get isExpired =>
      DateTime.now().millisecondsSinceEpoch > expiresAtMs;

  Map<String, Object?> toDb() => {
        'id': id,
        'owner_username': ownerUsername,
        'target_peer_id': targetPeerId,
        'packet_type': packetType,
        'packet_json': serializedPacketJson,
        'media_local_path': mediaLocalPath,
        'created_at_ms': createdAtMs,
        'expires_at_ms': expiresAtMs,
      };

  factory PendingRelayEntry.fromDb(Map<String, Object?> map) =>
      PendingRelayEntry(
        id: map['id'] as String,
        ownerUsername: map['owner_username'] as String,
        targetPeerId: map['target_peer_id'] as String,
        packetType: map['packet_type'] as String,
        serializedPacketJson: map['packet_json'] as String,
        mediaLocalPath: map['media_local_path'] as String?,
        createdAtMs: (map['created_at_ms'] as int?) ?? 0,
        expiresAtMs: (map['expires_at_ms'] as int?) ?? 0,
      );
}

class RouteAdvertisement {
  final String peerId;
  final String displayName;
  final String publicKeyBase64;
  final String avatarBase64;
  final int hopsAway;
  final String viaNodeName;
  final String? ipAddress;

  const RouteAdvertisement({
    required this.peerId,
    required this.displayName,
    required this.publicKeyBase64,
    this.avatarBase64 = '',
    required this.hopsAway,
    required this.viaNodeName,
    this.ipAddress,
  });

  Map<String, dynamic> toJson() => {
        'peerId': peerId,
        'displayName': displayName,
        'publicKeyBase64': publicKeyBase64,
        'avatarBase64': avatarBase64,
        'hopsAway': hopsAway,
        'viaNodeName': viaNodeName,
        'ipAddress': ipAddress,
      };

  factory RouteAdvertisement.fromJson(Map<String, dynamic> json) =>
      RouteAdvertisement(
        peerId: json['peerId'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
        publicKeyBase64: json['publicKeyBase64'] as String? ?? '',
        avatarBase64: json['avatarBase64'] as String? ?? '',
        hopsAway: json['hopsAway'] as int? ?? 1,
        viaNodeName: json['viaNodeName'] as String? ?? '',
        ipAddress: json['ipAddress'] as String?,
      );
}

class MeshPacket {
  static const int defaultHopLimit = 5;
  static const String broadcastTarget = '*';
  static const int maxFrameBytes = 1500000;

  final String packetId;
  final MeshPacketType type;
  final String senderId;
  final String senderName;
  final String senderPublicKey;
  final String senderAvatarBase64;
  final String receiverId;
  final int hopCount;
  final int maxHops;
  final List<String> visitedNodes;
  final String encryptedPayload;
  final String iv;
  final String ackForPacketId;
  final String? senderIp;
  final int voiceUdpPort;
  final String fileName;
  final int fileSizeBytes;
  final int totalChunks;
  final int chunkIndex;
  final String thumbnailBase64;
  final String groupId;
  final String groupName;
  final List<String> groupMembers;
  final String messageKind;
  final String senderDeviceId;
  final Map<String, Map<String, String>> memberEnvelopes;
  final List<RouteAdvertisement> routes;
  final int timestamp;

  MeshPacket({
    String? packetId,
    required this.type,
    required this.senderId,
    required this.senderName,
    required this.senderPublicKey,
    this.senderAvatarBase64 = '',
    required this.receiverId,
    this.hopCount = 0,
    this.maxHops = defaultHopLimit,
    this.visitedNodes = const [],
    this.encryptedPayload = '',
    this.iv = '',
    this.ackForPacketId = '',
    this.senderIp,
    this.voiceUdpPort = 0,
    this.fileName = '',
    this.fileSizeBytes = 0,
    this.totalChunks = 0,
    this.chunkIndex = 0,
    this.thumbnailBase64 = '',
    this.groupId = '',
    this.groupName = '',
    this.groupMembers = const [],
    this.messageKind = '',
    this.senderDeviceId = '',
    this.memberEnvelopes = const {},
    this.routes = const [],
    int? timestamp,
  })  : packetId = packetId ?? const Uuid().v4(),
        timestamp = timestamp ?? DateTime.now().millisecondsSinceEpoch;

  String get originPeerId => senderId;
  String get targetPeerId => receiverId;
  int get hopsTraversed => (hopCount + 1).clamp(1, 10);

  MeshPacket copyWith({
    int? hopCount,
    List<String>? visitedNodes,
  }) {
    return MeshPacket(
      packetId: packetId,
      type: type,
      senderId: senderId,
      senderName: senderName,
      senderPublicKey: senderPublicKey,
      senderAvatarBase64: senderAvatarBase64,
      receiverId: receiverId,
      hopCount: hopCount ?? this.hopCount,
      maxHops: maxHops,
      visitedNodes: visitedNodes ?? this.visitedNodes,
      encryptedPayload: encryptedPayload,
      iv: iv,
      ackForPacketId: ackForPacketId,
      senderIp: senderIp,
      voiceUdpPort: voiceUdpPort,
      fileName: fileName,
      fileSizeBytes: fileSizeBytes,
      totalChunks: totalChunks,
      chunkIndex: chunkIndex,
      thumbnailBase64: thumbnailBase64,
      groupId: groupId,
      groupName: groupName,
      groupMembers: groupMembers,
      messageKind: messageKind,
      senderDeviceId: senderDeviceId,
      memberEnvelopes: memberEnvelopes,
      routes: routes,
      timestamp: timestamp,
    );
  }

  List<int> toJsonBytes() => utf8.encode(jsonEncode(toJson()));

  Map<String, dynamic> toJson() => {
        'packetId': packetId,
        'type': type.name,
        'originPeerId': senderId,
        'targetPeerId': receiverId,
        'senderId': senderId,
        'senderName': senderName,
        'senderPublicKey': senderPublicKey,
        'senderAvatarBase64': senderAvatarBase64,
        'receiverId': receiverId,
        'hopCount': hopCount,
        'maxHops': maxHops,
        'visitedNodes': visitedNodes,
        'encryptedPayload': encryptedPayload,
        'iv': iv,
        'ackForPacketId': ackForPacketId,
        'senderIp': senderIp,
        'voiceUdpPort': voiceUdpPort,
        if (fileName.isNotEmpty) 'fileName': fileName,
        if (fileSizeBytes > 0) 'fileSizeBytes': fileSizeBytes,
        if (totalChunks > 0) 'totalChunks': totalChunks,
        if (chunkIndex > 0) 'chunkIndex': chunkIndex,
        if (thumbnailBase64.isNotEmpty) 'thumbnailBase64': thumbnailBase64,
        if (groupId.isNotEmpty) 'groupId': groupId,
        if (groupName.isNotEmpty) 'groupName': groupName,
        if (groupMembers.isNotEmpty) 'groupMembers': groupMembers,
        if (messageKind.isNotEmpty) 'messageKind': messageKind,
        if (senderDeviceId.isNotEmpty) 'senderDeviceId': senderDeviceId,
        if (memberEnvelopes.isNotEmpty) 'memberEnvelopes': memberEnvelopes,
        'routes': routes.map((r) => r.toJson()).toList(),
        'timestamp': timestamp,
      };

  static MeshPacket? fromJsonBytes(List<int> bytes) {
    try {
      final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      return fromJson(raw);
    } catch (_) {
      return null;
    }
  }

  static MeshPacket? fromJson(Map<String, dynamic> raw) {
    try {
      final typeStr = raw['type'] as String? ?? 'text';
      final type = MeshPacketType.values.firstWhere(
        (e) => e.name == typeStr,
        orElse: () => MeshPacketType.text,
      );
      final rawEnvelopes = raw['memberEnvelopes'] as Map<String, dynamic>?;
      final parsedEnvelopes = <String, Map<String, String>>{};
      if (rawEnvelopes != null) {
        for (final entry in rawEnvelopes.entries) {
          if (entry.value is Map) {
            final inner = (entry.value as Map)
                .map((k, v) => MapEntry(k.toString(), v.toString()));
            parsedEnvelopes[entry.key] = inner;
          }
        }
      }
      final origin = (raw['originPeerId'] as String?) ??
          (raw['senderId'] as String? ?? '');
      final target = (raw['targetPeerId'] as String?) ??
          (raw['receiverId'] as String? ?? '');
      return MeshPacket(
        packetId: raw['packetId'] as String?,
        type: type,
        senderId: origin,
        senderName: raw['senderName'] as String? ?? '',
        senderPublicKey: raw['senderPublicKey'] as String? ?? '',
        senderAvatarBase64: raw['senderAvatarBase64'] as String? ?? '',
        receiverId: target,
        hopCount: raw['hopCount'] as int? ?? 0,
        maxHops: raw['maxHops'] as int? ?? defaultHopLimit,
        visitedNodes: (raw['visitedNodes'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        encryptedPayload: raw['encryptedPayload'] as String? ?? '',
        iv: raw['iv'] as String? ?? '',
        ackForPacketId: raw['ackForPacketId'] as String? ?? '',
        senderIp: raw['senderIp'] as String?,
        voiceUdpPort: raw['voiceUdpPort'] as int? ?? 0,
        fileName: raw['fileName'] as String? ?? '',
        fileSizeBytes: raw['fileSizeBytes'] as int? ?? 0,
        totalChunks: raw['totalChunks'] as int? ?? 0,
        chunkIndex: raw['chunkIndex'] as int? ?? 0,
        thumbnailBase64: raw['thumbnailBase64'] as String? ?? '',
        groupId: raw['groupId'] as String? ?? '',
        groupName: raw['groupName'] as String? ?? '',
        groupMembers: (raw['groupMembers'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        messageKind: raw['messageKind'] as String? ?? '',
        senderDeviceId: raw['senderDeviceId'] as String? ?? '',
        memberEnvelopes: parsedEnvelopes,
        routes: (raw['routes'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(RouteAdvertisement.fromJson)
            .toList(),
        timestamp: raw['timestamp'] as int?,
      );
    } catch (_) {
      return null;
    }
  }
}

class DiscoveredServicePeer {
  final String address;
  final String? wifiAddress;
  final String? p2pAddress;
  final String? bleDeviceId;
  final String username;
  final String displayName;
  final String keyFingerprint;
  final String publicKeyBase64;
  final String avatarBase64;
  final String transportLabel;
  final Set<String> transports;
  final int tcpPort;
  final int lastSeenMs;
  final bool isOnline;

  const DiscoveredServicePeer({
    required this.address,
    this.wifiAddress,
    this.p2pAddress,
    this.bleDeviceId,
    required this.username,
    required this.displayName,
    required this.keyFingerprint,
    this.publicKeyBase64 = '',
    this.avatarBase64 = '',
    required this.transportLabel,
    this.transports = const {},
    required this.tcpPort,
    required this.lastSeenMs,
    this.isOnline = true,
  });

  DateTime get lastSeen => DateTime.fromMillisecondsSinceEpoch(lastSeenMs);

  DiscoveredServicePeer copyWith({
    int? lastSeenMs,
    bool? isOnline,
  }) {
    return DiscoveredServicePeer(
      address: address,
      wifiAddress: wifiAddress,
      p2pAddress: p2pAddress,
      bleDeviceId: bleDeviceId,
      username: username,
      displayName: displayName,
      keyFingerprint: keyFingerprint,
      publicKeyBase64: publicKeyBase64,
      avatarBase64: avatarBase64,
      transportLabel: transportLabel,
      transports: transports,
      tcpPort: tcpPort,
      lastSeenMs: lastSeenMs ?? this.lastSeenMs,
      isOnline: isOnline ?? this.isOnline,
    );
  }

  bool get hasWifi =>
      transports.contains('Wi-Fi') ||
      (wifiAddress != null && wifiAddress!.isNotEmpty) ||
      (p2pAddress != null && p2pAddress!.isNotEmpty);

  bool get hasBle =>
      transports.contains('BLE') ||
      (bleDeviceId != null && bleDeviceId!.isNotEmpty);

  String get transportBadge {
    if (hasWifi && hasBle) return 'Wi-Fi + BLE';
    if (hasWifi) return 'Wi-Fi';
    if (hasBle) return 'BLE';
    return transportLabel;
  }

  String get preferredAddress {
    if (wifiAddress != null && wifiAddress!.isNotEmpty) return wifiAddress!;
    if (p2pAddress != null && p2pAddress!.isNotEmpty) return p2pAddress!;
    if (bleDeviceId != null && bleDeviceId!.isNotEmpty) return 'ble:$bleDeviceId';
    return address;
  }

  String get detailSubtitle {
    if (wifiAddress != null && wifiAddress!.isNotEmpty) {
      return '$wifiAddress:$tcpPort';
    }
    if (p2pAddress != null && p2pAddress!.isNotEmpty) {
      return 'Wi-Fi Direct • $p2pAddress';
    }
    if (bleDeviceId != null && bleDeviceId!.isNotEmpty) {
      return 'BLE GATT • $bleDeviceId';
    }
    return transportLabel;
  }
}

class MeshRouteEntry {
  final String peerId;
  final String displayName;
  final String publicKeyBase64;
  final String avatarBase64;
  final String nextHopLinkId;
  final String? viaNodeName;
  final int hopCount;
  final bool isDirect;
  final String? ipAddress;

  const MeshRouteEntry({
    required this.peerId,
    required this.displayName,
    required this.publicKeyBase64,
    this.avatarBase64 = '',
    required this.nextHopLinkId,
    this.viaNodeName,
    required this.hopCount,
    required this.isDirect,
    this.ipAddress,
  });
}

class UserMeshSettings {
  final AppThemeOption themeOption;
  final bool meshEnabled;
  final bool meshExtenderEnabled;
  final int hopLimit;
  final bool backgroundRunningEnabled;
  final int autoPauseBatteryPercent;
  final bool windowsMinimizeToTray;

  const UserMeshSettings({
    this.themeOption = AppThemeOption.system,
    this.meshEnabled = true,
    this.meshExtenderEnabled = true,
    this.hopLimit = 5,
    this.backgroundRunningEnabled = true,
    this.autoPauseBatteryPercent = 20,
    this.windowsMinimizeToTray = true,
  });

  UserMeshSettings copyWith({
    AppThemeOption? themeOption,
    bool? meshEnabled,
    bool? meshExtenderEnabled,
    int? hopLimit,
    bool? backgroundRunningEnabled,
    int? autoPauseBatteryPercent,
    bool? windowsMinimizeToTray,
  }) {
    return UserMeshSettings(
      themeOption: themeOption ?? this.themeOption,
      meshEnabled: meshEnabled ?? this.meshEnabled,
      meshExtenderEnabled: meshExtenderEnabled ?? this.meshExtenderEnabled,
      hopLimit: hopLimit ?? this.hopLimit,
      backgroundRunningEnabled:
          backgroundRunningEnabled ?? this.backgroundRunningEnabled,
      autoPauseBatteryPercent:
          autoPauseBatteryPercent ?? this.autoPauseBatteryPercent,
      windowsMinimizeToTray:
          windowsMinimizeToTray ?? this.windowsMinimizeToTray,
    );
  }
}

class VoiceCallState {
  final VoiceCallPhase phase;
  final String callId;
  final String peerUsername;
  final String peerDisplayName;
  final String peerAvatarBase64;
  final String? peerIp;
  final int peerUdpPort;
  final bool isMuted;
  final bool isSpeakerOn;
  final int durationSeconds;
  final int packetsSent;
  final int packetsReceived;
  final String statusNote;

  const VoiceCallState({
    this.phase = VoiceCallPhase.idle,
    this.callId = '',
    this.peerUsername = '',
    this.peerDisplayName = '',
    this.peerAvatarBase64 = '',
    this.peerIp,
    this.peerUdpPort = 45455,
    this.isMuted = false,
    this.isSpeakerOn = true,
    this.durationSeconds = 0,
    this.packetsSent = 0,
    this.packetsReceived = 0,
    this.statusNote = '',
  });

  VoiceCallState copyWith({
    VoiceCallPhase? phase,
    String? callId,
    String? peerUsername,
    String? peerDisplayName,
    String? peerAvatarBase64,
    String? peerIp,
    int? peerUdpPort,
    bool? isMuted,
    bool? isSpeakerOn,
    int? durationSeconds,
    int? packetsSent,
    int? packetsReceived,
    String? statusNote,
  }) {
    return VoiceCallState(
      phase: phase ?? this.phase,
      callId: callId ?? this.callId,
      peerUsername: peerUsername ?? this.peerUsername,
      peerDisplayName: peerDisplayName ?? this.peerDisplayName,
      peerAvatarBase64: peerAvatarBase64 ?? this.peerAvatarBase64,
      peerIp: peerIp ?? this.peerIp,
      peerUdpPort: peerUdpPort ?? this.peerUdpPort,
      isMuted: isMuted ?? this.isMuted,
      isSpeakerOn: isSpeakerOn ?? this.isSpeakerOn,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      packetsSent: packetsSent ?? this.packetsSent,
      packetsReceived: packetsReceived ?? this.packetsReceived,
      statusNote: statusNote ?? this.statusNote,
    );
  }
}
