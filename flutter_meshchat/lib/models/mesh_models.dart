import 'dart:convert';
import 'package:uuid/uuid.dart';

enum AppThemeOption { system, light, dark }

enum PeerReachability { offline, directWifi, meshRelay }

enum MessageKind { text, image }

enum DeliveryStatus { pending, sent, delivered }

enum MeshPacketType {
  hello,
  text,
  image,
  ack,
  callOffer,
  callAccept,
  callDecline,
  callEnd,
}

enum VoiceCallPhase { idle, outgoingRinging, incomingRinging, active }

class LocalAccount {
  final String username;
  final String displayName;
  final String passwordHash;
  final String passwordSalt;
  final String publicKeyBase64;
  final String privateKeyJson;
  final int createdAt;

  const LocalAccount({
    required this.username,
    required this.displayName,
    required this.passwordHash,
    required this.passwordSalt,
    required this.publicKeyBase64,
    required this.privateKeyJson,
    required this.createdAt,
  });

  LocalAccount copyWith({String? displayName}) {
    return LocalAccount(
      username: username,
      displayName: displayName ?? this.displayName,
      passwordHash: passwordHash,
      passwordSalt: passwordSalt,
      publicKeyBase64: publicKeyBase64,
      privateKeyJson: privateKeyJson,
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
        'created_at': createdAt,
      };

  factory LocalAccount.fromDb(Map<String, Object?> map) => LocalAccount(
        username: map['username'] as String,
        displayName: map['display_name'] as String,
        passwordHash: map['password_hash'] as String,
        passwordSalt: map['password_salt'] as String,
        publicKeyBase64: map['public_key'] as String,
        privateKeyJson: map['private_key'] as String,
        createdAt: map['created_at'] as int,
      );
}

class PeerContact {
  final String ownerUsername;
  final String username;
  final String displayName;
  final String publicKeyBase64;
  final bool isFriend;
  final PeerReachability reachability;
  final int hopCount;
  final String? viaPeerName;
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
    required this.isFriend,
    required this.reachability,
    required this.hopCount,
    this.viaPeerName,
    this.lastIpAddress,
    this.deviceAddress,
    this.lastMessagePreview = '',
    required this.lastSeenMs,
    this.unreadCount = 0,
  });

  bool get isActiveOnline => reachability != PeerReachability.offline;

  Map<String, Object?> toDb() => {
        'owner_username': ownerUsername,
        'username': username,
        'display_name': displayName,
        'public_key': publicKeyBase64,
        'is_friend': isFriend ? 1 : 0,
        'reachability': reachability.name,
        'hop_count': hopCount,
        'via_peer_name': viaPeerName,
        'last_ip': lastIpAddress,
        'device_address': deviceAddress,
        'last_message_preview': lastMessagePreview,
        'last_seen_ms': lastSeenMs,
        'unread_count': unreadCount,
      };

  factory PeerContact.fromDb(Map<String, Object?> map) => PeerContact(
        ownerUsername: map['owner_username'] as String,
        username: map['username'] as String,
        displayName: map['display_name'] as String,
        publicKeyBase64: (map['public_key'] as String?) ?? '',
        isFriend: (map['is_friend'] as int? ?? 0) == 1,
        reachability: PeerReachability.values.firstWhere(
          (e) => e.name == map['reachability'],
          orElse: () => PeerReachability.offline,
        ),
        hopCount: (map['hop_count'] as int?) ?? 0,
        viaPeerName: map['via_peer_name'] as String?,
        lastIpAddress: map['last_ip'] as String?,
        deviceAddress: map['device_address'] as String?,
        lastMessagePreview: (map['last_message_preview'] as String?) ?? '',
        lastSeenMs: (map['last_seen_ms'] as int?) ?? 0,
        unreadCount: (map['unread_count'] as int?) ?? 0,
      );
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

class RouteAdvertisement {
  final String peerId;
  final String displayName;
  final String publicKeyBase64;
  final int hopsAway;
  final String viaNodeName;
  final String? ipAddress;

  const RouteAdvertisement({
    required this.peerId,
    required this.displayName,
    required this.publicKeyBase64,
    required this.hopsAway,
    required this.viaNodeName,
    this.ipAddress,
  });

  Map<String, dynamic> toJson() => {
        'peerId': peerId,
        'displayName': displayName,
        'publicKeyBase64': publicKeyBase64,
        'hopsAway': hopsAway,
        'viaNodeName': viaNodeName,
        'ipAddress': ipAddress,
      };

  factory RouteAdvertisement.fromJson(Map<String, dynamic> json) =>
      RouteAdvertisement(
        peerId: json['peerId'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
        publicKeyBase64: json['publicKeyBase64'] as String? ?? '',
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
  final String receiverId;
  final int hopCount;
  final int maxHops;
  final List<String> visitedNodes;
  final String encryptedPayload;
  final String iv;
  final String ackForPacketId;
  final String? senderIp;
  final int voiceUdpPort;
  final List<RouteAdvertisement> routes;
  final int timestamp;

  MeshPacket({
    String? packetId,
    required this.type,
    required this.senderId,
    required this.senderName,
    required this.senderPublicKey,
    required this.receiverId,
    this.hopCount = defaultHopLimit,
    this.maxHops = defaultHopLimit,
    this.visitedNodes = const [],
    this.encryptedPayload = '',
    this.iv = '',
    this.ackForPacketId = '',
    this.senderIp,
    this.voiceUdpPort = 0,
    this.routes = const [],
    int? timestamp,
  })  : packetId = packetId ?? const Uuid().v4(),
        timestamp = timestamp ?? DateTime.now().millisecondsSinceEpoch;

  int get hopsTraversed => (maxHops - hopCount + 1).clamp(1, 10);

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
      receiverId: receiverId,
      hopCount: hopCount ?? this.hopCount,
      maxHops: maxHops,
      visitedNodes: visitedNodes ?? this.visitedNodes,
      encryptedPayload: encryptedPayload,
      iv: iv,
      ackForPacketId: ackForPacketId,
      senderIp: senderIp,
      voiceUdpPort: voiceUdpPort,
      routes: routes,
      timestamp: timestamp,
    );
  }

  List<int> toJsonBytes() => utf8.encode(jsonEncode(toJson()));

  Map<String, dynamic> toJson() => {
        'packetId': packetId,
        'type': type.name,
        'senderId': senderId,
        'senderName': senderName,
        'senderPublicKey': senderPublicKey,
        'receiverId': receiverId,
        'hopCount': hopCount,
        'maxHops': maxHops,
        'visitedNodes': visitedNodes,
        'encryptedPayload': encryptedPayload,
        'iv': iv,
        'ackForPacketId': ackForPacketId,
        'senderIp': senderIp,
        'voiceUdpPort': voiceUdpPort,
        'routes': routes.map((r) => r.toJson()).toList(),
        'timestamp': timestamp,
      };

  static MeshPacket? fromJsonBytes(List<int> bytes) {
    try {
      final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final typeStr = raw['type'] as String? ?? 'text';
      final type = MeshPacketType.values.firstWhere(
        (e) => e.name == typeStr,
        orElse: () => MeshPacketType.text,
      );
      return MeshPacket(
        packetId: raw['packetId'] as String?,
        type: type,
        senderId: raw['senderId'] as String? ?? '',
        senderName: raw['senderName'] as String? ?? '',
        senderPublicKey: raw['senderPublicKey'] as String? ?? '',
        receiverId: raw['receiverId'] as String? ?? '',
        hopCount: raw['hopCount'] as int? ?? defaultHopLimit,
        maxHops: raw['maxHops'] as int? ?? defaultHopLimit,
        visitedNodes: (raw['visitedNodes'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        encryptedPayload: raw['encryptedPayload'] as String? ?? '',
        iv: raw['iv'] as String? ?? '',
        ackForPacketId: raw['ackForPacketId'] as String? ?? '',
        senderIp: raw['senderIp'] as String?,
        voiceUdpPort: raw['voiceUdpPort'] as int? ?? 0,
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
  final String username;
  final String displayName;
  final String keyFingerprint;
  final String transportLabel;
  final int tcpPort;
  final int lastSeenMs;

  const DiscoveredServicePeer({
    required this.address,
    required this.username,
    required this.displayName,
    required this.keyFingerprint,
    required this.transportLabel,
    required this.tcpPort,
    required this.lastSeenMs,
  });
}

class MeshRouteEntry {
  final String peerId;
  final String displayName;
  final String publicKeyBase64;
  final String nextHopLinkId;
  final String? viaNodeName;
  final int hopCount;
  final bool isDirect;
  final String? ipAddress;

  const MeshRouteEntry({
    required this.peerId,
    required this.displayName,
    required this.publicKeyBase64,
    required this.nextHopLinkId,
    this.viaNodeName,
    required this.hopCount,
    required this.isDirect,
    this.ipAddress,
  });
}

class UserMeshSettings {
  final AppThemeOption themeOption;
  final bool meshExtenderEnabled;
  final int hopLimit;
  final bool backgroundRunningEnabled;
  final int autoPauseBatteryPercent;
  final bool windowsMinimizeToTray;

  const UserMeshSettings({
    this.themeOption = AppThemeOption.system,
    this.meshExtenderEnabled = true,
    this.hopLimit = 5,
    this.backgroundRunningEnabled = true,
    this.autoPauseBatteryPercent = 20,
    this.windowsMinimizeToTray = true,
  });

  UserMeshSettings copyWith({
    AppThemeOption? themeOption,
    bool? meshExtenderEnabled,
    int? hopLimit,
    bool? backgroundRunningEnabled,
    int? autoPauseBatteryPercent,
    bool? windowsMinimizeToTray,
  }) {
    return UserMeshSettings(
      themeOption: themeOption ?? this.themeOption,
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
    this.peerIp,
    this.peerUdpPort = 48212,
    this.isMuted = false,
    this.isSpeakerOn = false,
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
