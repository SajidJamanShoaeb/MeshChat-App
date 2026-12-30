import 'dart:convert';
import 'package:uuid/uuid.dart';
import '../core/crypto/identity_tag_helper.dart';

enum AppThemeOption { system, light, dark }

enum PeerReachability { offline, directWifi, meshRelay }

enum MessageKind { text, image, video, audio, file, location, poll }

enum DeliveryStatus { pending, sent, delivered, read }

enum MeshPacketType {
  hello,
  presence,
  presencePing,
  heartbeat,
  peerOffline,
  routeReq,
  routeRep,
  routeErr,
  pingCheck,
  text,
  image,
  videoStart,
  videoChunk,
  fileStart,
  fileChunk,
  filePause,
  fileResume,
  fileCancel,
  voiceNote,
  groupCreate,
  groupMsg,
  groupDelete,
  deleteMsg,
  msgReact,
  msgEdit,
  msgPin,
  msgRead,
  typing,
  storyPost,
  storyView,
  pollCreate,
  pollVote,
  ack,
  callOffer,
  callAccept,
  callDecline,
  callEnd,
  videoCallOffer,
  videoCallAccept,
  videoCallDecline,
  videoCallEnd,
  videoFrame,
  voicePcm,
  peerGpsSync,
  sosAlert,
  sosStop,
}

enum VoiceCallPhase { idle, outgoingRinging, incomingRinging, active }

class LocalAccount {
  final String username;
  final String displayName;
  final String passwordHash;
  final String passwordSalt;
  final String publicKeyBase64;
  final String privateKeyJson;
  final String signingPublicKeyBase64;
  final String signingPrivateKeyJson;
  final String avatarBase64;
  final int createdAt;

  const LocalAccount({
    required this.username,
    required this.displayName,
    required this.passwordHash,
    required this.passwordSalt,
    required this.publicKeyBase64,
    required this.privateKeyJson,
    this.signingPublicKeyBase64 = '',
    this.signingPrivateKeyJson = '',
    this.avatarBase64 = '',
    required this.createdAt,
  });

  String get shortTag => IdentityTagHelper.shortHexTag(
        publicKeyBase64: publicKeyBase64,
        username: username,
      );

  String get taggedDisplayName => IdentityTagHelper.formatTaggedName(
        displayName,
        tag: shortTag,
      );

  LocalAccount copyWith({
    String? displayName,
    String? avatarBase64,
    String? passwordHash,
    String? passwordSalt,
    String? signingPublicKeyBase64,
    String? signingPrivateKeyJson,
  }) {
    return LocalAccount(
      username: username,
      displayName: displayName ?? this.displayName,
      passwordHash: passwordHash ?? this.passwordHash,
      passwordSalt: passwordSalt ?? this.passwordSalt,
      publicKeyBase64: publicKeyBase64,
      privateKeyJson: privateKeyJson,
      signingPublicKeyBase64:
          signingPublicKeyBase64 ?? this.signingPublicKeyBase64,
      signingPrivateKeyJson:
          signingPrivateKeyJson ?? this.signingPrivateKeyJson,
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
        'signing_public_key': signingPublicKeyBase64,
        'signing_private_key': signingPrivateKeyJson,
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
        signingPublicKeyBase64: (map['signing_public_key'] as String?) ?? '',
        signingPrivateKeyJson: (map['signing_private_key'] as String?) ?? '',
        avatarBase64: (map['avatar_base64'] as String?) ?? '',
        createdAt: map['created_at'] as int,
      );
}

class PeerContact {
  final String ownerUsername;
  final String username;
  final String displayName;
  final String publicKeyBase64;
  final String signingPublicKeyBase64;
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
  final bool isMuted;
  final bool isBlocked;
  final int tcpPort;
  final int udpPort;

  const PeerContact({
    required this.ownerUsername,
    required this.username,
    required this.displayName,
    required this.publicKeyBase64,
    this.signingPublicKeyBase64 = '',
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
    this.isMuted = false,
    this.isBlocked = false,
    this.tcpPort = 45455,
    this.udpPort = 45456,
  });

  String? get ipAddress => effectiveWifiIp;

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

  String get shortTag => IdentityTagHelper.shortHexTag(
        publicKeyBase64: publicKeyBase64,
        username: username,
      );

  String get taggedDisplayName => IdentityTagHelper.formatTaggedName(
        displayName,
        tag: shortTag,
      );

  PeerContact copyWith({
    String? displayName,
    String? publicKeyBase64,
    String? signingPublicKeyBase64,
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
    bool? isMuted,
    bool? isBlocked,
    int? tcpPort,
    int? udpPort,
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
      signingPublicKeyBase64:
          signingPublicKeyBase64 ?? this.signingPublicKeyBase64,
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
      isMuted: isMuted ?? this.isMuted,
      isBlocked: isBlocked ?? this.isBlocked,
      tcpPort: tcpPort ?? this.tcpPort,
      udpPort: udpPort ?? this.udpPort,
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
      'signing_public_key': signingPublicKeyBase64,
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
      'is_muted': isMuted ? 1 : 0,
      'is_blocked': isBlocked ? 1 : 0,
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
      signingPublicKeyBase64: (map['signing_public_key'] as String?) ?? '',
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
      isMuted: (map['is_muted'] as int? ?? 0) == 1,
      isBlocked: (map['is_blocked'] as int? ?? 0) == 1,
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
  final int fileSizeBytes;
  final bool isDownloaded;
  final String? downloadedPath;
  final Map<String, String> reactions;
  final String? replyToId;
  final String? replyToSender;
  final String? replyToPreview;
  final int readAtMs;
  final bool isEdited;
  final bool isDeleted;
  final bool isPinned;
  final String? metadataJson;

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
    this.hopCount = 0,
    this.viaPath = '',
    this.fileSizeBytes = 0,
    this.isDownloaded = false,
    this.downloadedPath,
    this.reactions = const {},
    this.replyToId,
    this.replyToSender,
    this.replyToPreview,
    this.readAtMs = 0,
    this.isEdited = false,
    this.isDeleted = false,
    this.isPinned = false,
    this.metadataJson,
  });

  Map<String, dynamic> get metadataMap {
    if (metadataJson == null || metadataJson!.isEmpty) return const {};
    try {
      final decoded = jsonDecode(metadataJson!);
      if (decoded is Map) {
        return decoded.cast<String, dynamic>();
      }
    } catch (_) {}
    return const {};
  }

  ChatMessage copyWith({
    String? content,
    MessageKind? kind,
    String? mediaLocalPath,
    bool clearMediaLocalPath = false,
    DeliveryStatus? status,
    int? hopCount,
    String? viaPath,
    int? fileSizeBytes,
    bool? isDownloaded,
    String? downloadedPath,
    Map<String, String>? reactions,
    String? replyToId,
    String? replyToSender,
    String? replyToPreview,
    int? readAtMs,
    bool? isEdited,
    bool? isDeleted,
    bool? isPinned,
    String? metadataJson,
  }) {
    return ChatMessage(
      id: id,
      ownerUsername: ownerUsername,
      peerUsername: peerUsername,
      senderId: senderId,
      receiverId: receiverId,
      content: content ?? this.content,
      kind: kind ?? this.kind,
      mediaLocalPath:
          clearMediaLocalPath ? null : (mediaLocalPath ?? this.mediaLocalPath),
      timestamp: timestamp,
      isOutgoing: isOutgoing,
      status: status ?? this.status,
      hopCount: hopCount ?? this.hopCount,
      viaPath: viaPath ?? this.viaPath,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      isDownloaded: isDownloaded ?? this.isDownloaded,
      downloadedPath: downloadedPath ?? this.downloadedPath,
      reactions: reactions ?? this.reactions,
      replyToId: replyToId ?? this.replyToId,
      replyToSender: replyToSender ?? this.replyToSender,
      replyToPreview: replyToPreview ?? this.replyToPreview,
      readAtMs: readAtMs ?? this.readAtMs,
      isEdited: isEdited ?? this.isEdited,
      isDeleted: isDeleted ?? this.isDeleted,
      isPinned: isPinned ?? this.isPinned,
      metadataJson: metadataJson ?? this.metadataJson,
    );
  }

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
        'file_size_bytes': fileSizeBytes,
        'is_downloaded': isDownloaded ? 1 : 0,
        'downloaded_path': downloadedPath,
        'reactions_json': jsonEncode(reactions),
        'reply_to_id': replyToId,
        'reply_to_sender': replyToSender,
        'reply_to_preview': replyToPreview,
        'read_at_ms': readAtMs,
        'is_edited': isEdited ? 1 : 0,
        'is_deleted': isDeleted ? 1 : 0,
        'is_pinned': isPinned ? 1 : 0,
        'metadata_json': metadataJson,
      };

  factory ChatMessage.fromDb(Map<String, Object?> map) {
    final rawReact = map['reactions_json'] as String? ?? '{}';
    var parsedReact = <String, String>{};
    try {
      final decoded = jsonDecode(rawReact);
      if (decoded is Map) {
        parsedReact = decoded.map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        );
      }
    } catch (_) {}

    return ChatMessage(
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
      fileSizeBytes: (map['file_size_bytes'] as int?) ?? 0,
      isDownloaded: (map['is_downloaded'] as int? ?? 0) == 1,
      downloadedPath: map['downloaded_path'] as String?,
      reactions: parsedReact,
      replyToId: map['reply_to_id'] as String?,
      replyToSender: map['reply_to_sender'] as String?,
      replyToPreview: map['reply_to_preview'] as String?,
      readAtMs: (map['read_at_ms'] as int?) ?? 0,
      isEdited: (map['is_edited'] as int? ?? 0) == 1,
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
      isPinned: (map['is_pinned'] as int? ?? 0) == 1,
      metadataJson: map['metadata_json'] as String?,
    );
  }
}

class MeshGroup {
  final String groupId;
  final String ownerUsername;
  final String groupName;
  final String creatorUsername;
  final String adminPeerId;
  final List<String> members;
  final String lastMessagePreview;
  final int lastActivityMs;
  final int unreadCount;
  final bool isMuted;

  const MeshGroup({
    required this.groupId,
    required this.ownerUsername,
    required this.groupName,
    required this.creatorUsername,
    this.adminPeerId = '',
    required this.members,
    this.lastMessagePreview = '',
    required this.lastActivityMs,
    this.unreadCount = 0,
    this.isMuted = false,
  });

  String get peerKey => 'group:$groupId';

  /// Returns true for temporary BLE transport placeholder IDs (e.g. ble_4cb7a3c0bc2c).
  static bool isTemporaryBleId(String id) =>
      id.trim().toLowerCase().startsWith('ble_');

  /// Normalizes, deduplicates, and strips empty or raw ble_* transport IDs from group members.
  static List<String> sanitizeMembers(Iterable<String> raw) {
    final seen = <String>{};
    final out = <String>[];
    for (final entry in raw) {
      final norm = entry.trim().toLowerCase();
      if (norm.isEmpty || isTemporaryBleId(norm)) continue;
      if (seen.add(norm)) out.add(norm);
    }
    return out;
  }

  /// Immutable creator/admin peerId (falls back to creatorUsername for legacy rows).
  String get effectiveAdminPeerId => (adminPeerId.trim().isNotEmpty
          ? adminPeerId
          : creatorUsername)
      .trim()
      .toLowerCase();

  MeshGroup copyWith({
    String? groupName,
    String? adminPeerId,
    List<String>? members,
    String? lastMessagePreview,
    int? lastActivityMs,
    int? unreadCount,
    bool? isMuted,
  }) {
    return MeshGroup(
      groupId: groupId,
      ownerUsername: ownerUsername,
      groupName: groupName ?? this.groupName,
      creatorUsername: creatorUsername,
      adminPeerId: adminPeerId ?? this.adminPeerId,
      members: sanitizeMembers(members ?? this.members),
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastActivityMs: lastActivityMs ?? this.lastActivityMs,
      unreadCount: unreadCount ?? this.unreadCount,
      isMuted: isMuted ?? this.isMuted,
    );
  }

  Map<String, Object?> toDb() => {
        'group_id': groupId,
        'owner_username': ownerUsername,
        'group_name': groupName,
        'creator_username': creatorUsername,
        'admin_peer_id': effectiveAdminPeerId,
        'members_json': jsonEncode(sanitizeMembers(members)),
        'last_message_preview': lastMessagePreview,
        'last_activity_ms': lastActivityMs,
        'unread_count': unreadCount,
        'is_muted': isMuted ? 1 : 0,
      };

  factory MeshGroup.fromDb(Map<String, Object?> map) {
    final rawMembers = map['members_json'] as String? ?? '[]';
    List<String> parsedMembers = const [];
    try {
      parsedMembers = sanitizeMembers(
        (jsonDecode(rawMembers) as List<dynamic>).map((e) => e.toString()),
      );
    } catch (_) {}
    final creator = (map['creator_username'] as String?) ?? '';
    final admin = (map['admin_peer_id'] as String?)?.trim() ?? '';
    return MeshGroup(
      groupId: map['group_id'] as String,
      ownerUsername: map['owner_username'] as String,
      groupName: map['group_name'] as String,
      creatorUsername: creator,
      adminPeerId: admin.isNotEmpty ? admin.toLowerCase() : creator.trim().toLowerCase(),
      members: parsedMembers,
      lastMessagePreview: (map['last_message_preview'] as String?) ?? '',
      lastActivityMs: (map['last_activity_ms'] as int?) ?? 0,
      unreadCount: (map['unread_count'] as int?) ?? 0,
      isMuted: (map['is_muted'] as int? ?? 0) == 1,
    );
  }
}

class MeshStory {
  final String id;
  final String ownerUsername;
  final String authorUsername;
  final String authorDisplayName;
  final String authorAvatarBase64;
  final String kind; // 'text' | 'image'
  final String content;
  final int bgColorValue;
  final String? mediaLocalPath;
  final List<String> viewers;
  final int createdAtMs;
  final int expiresAtMs;

  const MeshStory({
    required this.id,
    required this.ownerUsername,
    required this.authorUsername,
    required this.authorDisplayName,
    this.authorAvatarBase64 = '',
    required this.kind,
    required this.content,
    this.bgColorValue = 0xFF0B6E5C,
    this.mediaLocalPath,
    this.viewers = const [],
    required this.createdAtMs,
    required this.expiresAtMs,
  });

  bool get isExpired => DateTime.now().millisecondsSinceEpoch > expiresAtMs;

  MeshStory copyWith({
    List<String>? viewers,
    String? mediaLocalPath,
  }) {
    return MeshStory(
      id: id,
      ownerUsername: ownerUsername,
      authorUsername: authorUsername,
      authorDisplayName: authorDisplayName,
      authorAvatarBase64: authorAvatarBase64,
      kind: kind,
      content: content,
      bgColorValue: bgColorValue,
      mediaLocalPath: mediaLocalPath ?? this.mediaLocalPath,
      viewers: viewers ?? this.viewers,
      createdAtMs: createdAtMs,
      expiresAtMs: expiresAtMs,
    );
  }

  Map<String, Object?> toDb() => {
        'id': id,
        'owner_username': ownerUsername,
        'author_username': authorUsername,
        'author_display_name': authorDisplayName,
        'author_avatar_base64': authorAvatarBase64,
        'kind': kind,
        'content': content,
        'bg_color': bgColorValue,
        'media_local_path': mediaLocalPath,
        'viewers_json': jsonEncode(viewers),
        'created_at_ms': createdAtMs,
        'expires_at_ms': expiresAtMs,
      };

  factory MeshStory.fromDb(Map<String, Object?> map) {
    List<String> parsedViewers = const [];
    try {
      parsedViewers = (jsonDecode((map['viewers_json'] as String?) ?? '[]')
              as List<dynamic>)
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {}
    return MeshStory(
      id: map['id'] as String,
      ownerUsername: map['owner_username'] as String,
      authorUsername: map['author_username'] as String,
      authorDisplayName: (map['author_display_name'] as String?) ?? '',
      authorAvatarBase64: (map['author_avatar_base64'] as String?) ?? '',
      kind: (map['kind'] as String?) ?? 'text',
      content: (map['content'] as String?) ?? '',
      bgColorValue: (map['bg_color'] as int?) ?? 0xFF0B6E5C,
      mediaLocalPath: map['media_local_path'] as String?,
      viewers: parsedViewers,
      createdAtMs: (map['created_at_ms'] as int?) ?? 0,
      expiresAtMs: (map['expires_at_ms'] as int?) ?? 0,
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
  final int rssiDbm;
  final bool isWifiTransport;
  final List<String> pathTrace;

  const RouteAdvertisement({
    required this.peerId,
    required this.displayName,
    required this.publicKeyBase64,
    this.avatarBase64 = '',
    required this.hopsAway,
    required this.viaNodeName,
    this.ipAddress,
    this.rssiDbm = -50,
    this.isWifiTransport = true,
    this.pathTrace = const [],
  });

  String get shortTag => IdentityTagHelper.shortHexTag(
        publicKeyBase64: publicKeyBase64,
        username: peerId,
      );

  String get taggedDisplayName => IdentityTagHelper.formatTaggedName(
        displayName,
        tag: shortTag,
      );

  Map<String, dynamic> toJson() => {
        'peerId': peerId,
        'displayName': displayName,
        'publicKeyBase64': publicKeyBase64,
        'avatarBase64': avatarBase64,
        'hopsAway': hopsAway,
        'viaNodeName': viaNodeName,
        'ipAddress': ipAddress,
        'rssiDbm': rssiDbm,
        'isWifiTransport': isWifiTransport,
        if (pathTrace.isNotEmpty) 'pathTrace': pathTrace,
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
        rssiDbm: (json['rssiDbm'] as num?)?.toInt() ?? -50,
        isWifiTransport: json['isWifiTransport'] as bool? ?? true,
        pathTrace: (json['pathTrace'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class MeshPacket {
  static const int unlimitedHopLimit = 0;
  static const int defaultHopLimit = unlimitedHopLimit;
  static const String broadcastTarget = '*';
  static const int maxFrameBytes = 1500000;
  static const int maxFileSizeBytes = 500 * 1024 * 1024;
  static const int relaySegmentSizeBytes = 50 * 1024 * 1024;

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
  final List<String> pathTrace;
  final String encryptedPayload;
  final String iv;
  final String ackForPacketId;
  final String? senderIp;
  final int senderTcpPort;
  final int senderUdpPort;
  final int voiceUdpPort;
  final String fileName;
  final int fileSizeBytes;
  final int totalChunks;
  final int chunkIndex;
  final int segmentIndex;
  final int totalSegments;
  final List<int> selectedSegments;
  final String thumbnailBase64;
  final String groupId;
  final String groupName;
  final List<String> groupMembers;
  final String messageKind;
  final String senderDeviceId;
  final Map<String, Map<String, String>> memberEnvelopes;
  final String? replyToId;
  final String? replyToSender;
  final String? replyToPreview;
  final String? metadataJson;
  final List<RouteAdvertisement> routes;
  final String senderSigningKey;
  final String signatureBase64;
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
    this.pathTrace = const [],
    this.encryptedPayload = '',
    this.iv = '',
    this.ackForPacketId = '',
    this.senderIp,
    this.senderTcpPort = 45455,
    this.senderUdpPort = 45456,
    this.voiceUdpPort = 0,
    this.fileName = '',
    this.fileSizeBytes = 0,
    this.totalChunks = 0,
    this.chunkIndex = 0,
    this.segmentIndex = 0,
    this.totalSegments = 0,
    this.selectedSegments = const [],
    this.thumbnailBase64 = '',
    this.groupId = '',
    this.groupName = '',
    this.groupMembers = const [],
    this.messageKind = '',
    this.senderDeviceId = '',
    this.memberEnvelopes = const {},
    this.replyToId,
    this.replyToSender,
    this.replyToPreview,
    this.metadataJson,
    this.routes = const [],
    this.senderSigningKey = '',
    this.signatureBase64 = '',
    int? timestamp,
  })  : packetId = packetId ?? const Uuid().v4(),
        timestamp = timestamp ?? DateTime.now().millisecondsSinceEpoch;

  String get originPeerId => senderId;
  String get targetPeerId => receiverId;
  bool get isUnlimitedHops => maxHops <= 0;
  int get hopsTraversed => hopCount < 0 ? 1 : hopCount + 1;
  List<String> get effectivePathTrace =>
      pathTrace.isNotEmpty ? pathTrace : visitedNodes;

  MeshPacket copyWith({
    int? hopCount,
    List<String>? visitedNodes,
    List<String>? pathTrace,
    int? senderTcpPort,
    int? senderUdpPort,
    List<int>? selectedSegments,
    String? metadataJson,
    String? senderSigningKey,
    String? signatureBase64,
    String? receiverId,
  }) {
    return MeshPacket(
      packetId: packetId,
      type: type,
      senderId: senderId,
      senderName: senderName,
      senderPublicKey: senderPublicKey,
      senderAvatarBase64: senderAvatarBase64,
      receiverId: receiverId ?? this.receiverId,
      hopCount: hopCount ?? this.hopCount,
      maxHops: maxHops,
      visitedNodes: visitedNodes ?? this.visitedNodes,
      pathTrace: pathTrace ?? this.pathTrace,
      encryptedPayload: encryptedPayload,
      iv: iv,
      ackForPacketId: ackForPacketId,
      senderIp: senderIp,
      senderTcpPort: senderTcpPort ?? this.senderTcpPort,
      senderUdpPort: senderUdpPort ?? this.senderUdpPort,
      voiceUdpPort: voiceUdpPort,
      fileName: fileName,
      fileSizeBytes: fileSizeBytes,
      totalChunks: totalChunks,
      chunkIndex: chunkIndex,
      segmentIndex: segmentIndex,
      totalSegments: totalSegments,
      selectedSegments: selectedSegments ?? this.selectedSegments,
      thumbnailBase64: thumbnailBase64,
      groupId: groupId,
      groupName: groupName,
      groupMembers: groupMembers,
      messageKind: messageKind,
      senderDeviceId: senderDeviceId,
      memberEnvelopes: memberEnvelopes,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToPreview: replyToPreview,
      metadataJson: metadataJson ?? this.metadataJson,
      routes: routes,
      senderSigningKey: senderSigningKey ?? this.senderSigningKey,
      signatureBase64: signatureBase64 ?? this.signatureBase64,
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
        if (pathTrace.isNotEmpty) 'pathTrace': pathTrace,
        'encryptedPayload': encryptedPayload,
        'iv': iv,
        'ackForPacketId': ackForPacketId,
        'senderIp': senderIp,
        if (senderTcpPort > 0) 'tcpPort': senderTcpPort,
        if (senderUdpPort > 0) 'udpPort': senderUdpPort,
        'voiceUdpPort': voiceUdpPort,
        if (fileName.isNotEmpty) 'fileName': fileName,
        if (fileSizeBytes > 0) 'fileSizeBytes': fileSizeBytes,
        if (totalChunks > 0) 'totalChunks': totalChunks,
        if (chunkIndex > 0) 'chunkIndex': chunkIndex,
        if (segmentIndex > 0) 'segmentIndex': segmentIndex,
        if (totalSegments > 0) 'totalSegments': totalSegments,
        if (selectedSegments.isNotEmpty) 'selectedSegments': selectedSegments,
        if (thumbnailBase64.isNotEmpty) 'thumbnailBase64': thumbnailBase64,
        if (groupId.isNotEmpty) 'groupId': groupId,
        if (groupName.isNotEmpty) 'groupName': groupName,
        if (groupMembers.isNotEmpty) 'groupMembers': groupMembers,
        if (messageKind.isNotEmpty) 'messageKind': messageKind,
        if (senderDeviceId.isNotEmpty) 'senderDeviceId': senderDeviceId,
        if (memberEnvelopes.isNotEmpty) 'memberEnvelopes': memberEnvelopes,
        if (replyToId != null && replyToId!.isNotEmpty) 'replyToId': replyToId,
        if (replyToSender != null && replyToSender!.isNotEmpty)
          'replyToSender': replyToSender,
        if (replyToPreview != null && replyToPreview!.isNotEmpty)
          'replyToPreview': replyToPreview,
        if (metadataJson != null && metadataJson!.isNotEmpty)
          'metadataJson': metadataJson,
        if (senderSigningKey.isNotEmpty) 'senderSigningKey': senderSigningKey,
        if (signatureBase64.isNotEmpty) 'signatureBase64': signatureBase64,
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
        pathTrace: (raw['pathTrace'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        encryptedPayload: raw['encryptedPayload'] as String? ?? '',
        iv: raw['iv'] as String? ?? '',
        ackForPacketId: raw['ackForPacketId'] as String? ?? '',
        senderIp: (raw['senderIp'] as String?) ?? (raw['myIp'] as String?),
        senderTcpPort: (raw['tcpPort'] as num?)?.toInt() ??
            (raw['senderTcpPort'] as num?)?.toInt() ??
            0,
        senderUdpPort: (raw['udpPort'] as num?)?.toInt() ??
            (raw['senderUdpPort'] as num?)?.toInt() ??
            0,
        voiceUdpPort: (raw['voiceUdpPort'] as num?)?.toInt() ?? 0,
        fileName: raw['fileName'] as String? ?? '',
        fileSizeBytes: raw['fileSizeBytes'] as int? ?? 0,
        totalChunks: raw['totalChunks'] as int? ?? 0,
        chunkIndex: raw['chunkIndex'] as int? ?? 0,
        segmentIndex: raw['segmentIndex'] as int? ?? 0,
        totalSegments: raw['totalSegments'] as int? ?? 0,
        selectedSegments: (raw['selectedSegments'] as List<dynamic>? ?? const [])
            .whereType<num>()
            .map((e) => e.toInt())
            .toList(),
        thumbnailBase64: raw['thumbnailBase64'] as String? ?? '',
        groupId: raw['groupId'] as String? ?? '',
        groupName: raw['groupName'] as String? ?? '',
        groupMembers: (raw['groupMembers'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        messageKind: raw['messageKind'] as String? ?? '',
        senderDeviceId: raw['senderDeviceId'] as String? ?? '',
        memberEnvelopes: parsedEnvelopes,
        replyToId: raw['replyToId'] as String?,
        replyToSender: raw['replyToSender'] as String?,
        replyToPreview: raw['replyToPreview'] as String?,
        metadataJson: raw['metadataJson'] as String?,
        senderSigningKey: raw['senderSigningKey'] as String? ?? '',
        signatureBase64: raw['signatureBase64'] as String? ?? '',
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
  final String shortTagHint;
  final String transportLabel;
  final Set<String> transports;
  final int tcpPort;
  final int udpPort;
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
    this.shortTagHint = '',
    required this.transportLabel,
    this.transports = const {},
    this.tcpPort = 45455,
    this.udpPort = 45456,
    required this.lastSeenMs,
    this.isOnline = true,
  });

  String? get ipAddress {
    if (wifiAddress != null && wifiAddress!.isNotEmpty) return wifiAddress;
    if (p2pAddress != null && p2pAddress!.isNotEmpty) return p2pAddress;
    if (address.contains('.') && !address.startsWith('ble:')) return address;
    return null;
  }

  DateTime get lastSeen => DateTime.fromMillisecondsSinceEpoch(lastSeenMs);

  String get shortTag => IdentityTagHelper.shortHexTag(
        publicKeyBase64: publicKeyBase64,
        username: username,
        tagHint: shortTagHint,
      );

  String get taggedDisplayName => IdentityTagHelper.formatTaggedName(
        displayName,
        tag: shortTag,
      );

  DiscoveredServicePeer copyWith({
    int? lastSeenMs,
    bool? isOnline,
    String? shortTagHint,
    int? tcpPort,
    int? udpPort,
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
      shortTagHint: shortTagHint ?? this.shortTagHint,
      transportLabel: transportLabel,
      transports: transports,
      tcpPort: tcpPort ?? this.tcpPort,
      udpPort: udpPort ?? this.udpPort,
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

typedef MeshRoute = MeshRouteEntry;

class MeshRouteEntry {
  final String peerId;
  final String displayName;
  final String publicKeyBase64;
  final String avatarBase64;
  final String nextHopLinkId;
  final String nextHopPeerId;
  final String? viaNodeName;
  final int hopCount;
  final bool isDirect;
  final String? ipAddress;
  final List<String> pathTrace;
  final int lastUpdatedMs;
  final int rssiDbm;
  final bool isWifiTransport;

  const MeshRouteEntry({
    required this.peerId,
    required this.displayName,
    required this.publicKeyBase64,
    this.avatarBase64 = '',
    required this.nextHopLinkId,
    this.nextHopPeerId = '',
    this.viaNodeName,
    required this.hopCount,
    required this.isDirect,
    this.ipAddress,
    this.pathTrace = const [],
    this.lastUpdatedMs = 0,
    this.rssiDbm = -50,
    this.isWifiTransport = true,
  });

  String get destinationPeerId => peerId;
  String get effectiveNextHopPeerId =>
      nextHopPeerId.isNotEmpty ? nextHopPeerId : peerId;
  DateTime get lastUpdated =>
      DateTime.fromMillisecondsSinceEpoch(lastUpdatedMs);
  int get signalScore => (isWifiTransport ? 1000 : 0) + rssiDbm;

  String? formatPathSummary({String? localUsername}) {
    final cleaned = pathTrace
        .map((e) => e.trim())
        .where(
          (e) =>
              e.isNotEmpty &&
              (localUsername == null ||
                  e.toLowerCase() != localUsername.toLowerCase()) &&
              e.toLowerCase() != peerId.toLowerCase(),
        )
        .toList();
    if (cleaned.isNotEmpty) {
      return cleaned.join(' → ');
    }
    if (viaNodeName != null && viaNodeName!.trim().isNotEmpty) {
      return viaNodeName!.trim();
    }
    return null;
  }

  String get shortTag => IdentityTagHelper.shortHexTag(
        publicKeyBase64: publicKeyBase64,
        username: peerId,
      );

  String get taggedDisplayName => IdentityTagHelper.formatTaggedName(
        displayName,
        tag: shortTag,
      );
}

enum SosScope {
  friendsOnly,
  publicAll;

  String get wireValue =>
      this == SosScope.publicAll ? 'PUBLIC_ALL' : 'FRIENDS_ONLY';

  static SosScope fromWire(String? raw) {
    final norm = (raw ?? '').trim().toUpperCase();
    if (norm == 'PUBLIC_ALL') return SosScope.publicAll;
    return SosScope.friendsOnly;
  }
}

class IncomingNotificationEvent {
  final String conversationKey;
  final String senderUsername;
  final String senderDisplayName;
  final String groupName;
  final bool isGroup;
  final String title;
  final String body;
  final MessageKind kind;

  const IncomingNotificationEvent({
    required this.conversationKey,
    required this.senderUsername,
    required this.senderDisplayName,
    this.groupName = '',
    this.isGroup = false,
    required this.title,
    required this.body,
    required this.kind,
  });
}

class UserMeshSettings {
  final AppThemeOption themeOption;
  final bool meshEnabled;
  final bool meshExtenderEnabled;
  final int hopLimit;
  final bool backgroundRunningEnabled;
  final bool disasterRescueModeEnabled;
  final int autoPauseBatteryPercent;
  final bool windowsMinimizeToTray;
  final bool offlineGpsEnabled;
  final bool tacticalRadarEnabled;
  final bool breadcrumbTrackerEnabled;
  final bool sosBeaconEnabled;
  final bool internetSosBridgeEnabled;
  final bool messageNotificationsEnabled;
  final bool chatSoundsEnabled;
  final bool appLockEnabled;
  final String appPinHash;
  final String appPinSalt;
  final bool biometricLockEnabled;

  const UserMeshSettings({
    this.themeOption = AppThemeOption.system,
    this.meshEnabled = true,
    this.meshExtenderEnabled = true,
    this.hopLimit = MeshPacket.unlimitedHopLimit,
    this.backgroundRunningEnabled = true,
    this.disasterRescueModeEnabled = false,
    this.autoPauseBatteryPercent = 20,
    this.windowsMinimizeToTray = true,
    this.offlineGpsEnabled = true,
    this.tacticalRadarEnabled = true,
    this.breadcrumbTrackerEnabled = false,
    this.sosBeaconEnabled = true,
    this.internetSosBridgeEnabled = true,
    this.messageNotificationsEnabled = true,
    this.chatSoundsEnabled = true,
    this.appLockEnabled = false,
    this.appPinHash = '',
    this.appPinSalt = '',
    this.biometricLockEnabled = false,
  });

  bool get isUnlimitedHops => hopLimit <= 0;
  bool get hasAppPin => appPinHash.isNotEmpty && appPinSalt.isNotEmpty;

  UserMeshSettings copyWith({
    AppThemeOption? themeOption,
    bool? meshEnabled,
    bool? meshExtenderEnabled,
    int? hopLimit,
    bool? backgroundRunningEnabled,
    bool? disasterRescueModeEnabled,
    int? autoPauseBatteryPercent,
    bool? windowsMinimizeToTray,
    bool? offlineGpsEnabled,
    bool? tacticalRadarEnabled,
    bool? breadcrumbTrackerEnabled,
    bool? sosBeaconEnabled,
    bool? internetSosBridgeEnabled,
    bool? messageNotificationsEnabled,
    bool? chatSoundsEnabled,
    bool? appLockEnabled,
    String? appPinHash,
    String? appPinSalt,
    bool? biometricLockEnabled,
  }) {
    return UserMeshSettings(
      themeOption: themeOption ?? this.themeOption,
      meshEnabled: meshEnabled ?? this.meshEnabled,
      meshExtenderEnabled: meshExtenderEnabled ?? this.meshExtenderEnabled,
      hopLimit: hopLimit ?? this.hopLimit,
      backgroundRunningEnabled:
          backgroundRunningEnabled ?? this.backgroundRunningEnabled,
      disasterRescueModeEnabled:
          disasterRescueModeEnabled ?? this.disasterRescueModeEnabled,
      autoPauseBatteryPercent:
          autoPauseBatteryPercent ?? this.autoPauseBatteryPercent,
      windowsMinimizeToTray:
          windowsMinimizeToTray ?? this.windowsMinimizeToTray,
      offlineGpsEnabled: offlineGpsEnabled ?? this.offlineGpsEnabled,
      tacticalRadarEnabled: tacticalRadarEnabled ?? this.tacticalRadarEnabled,
      breadcrumbTrackerEnabled:
          breadcrumbTrackerEnabled ?? this.breadcrumbTrackerEnabled,
      sosBeaconEnabled: sosBeaconEnabled ?? this.sosBeaconEnabled,
      internetSosBridgeEnabled:
          internetSosBridgeEnabled ?? this.internetSosBridgeEnabled,
      messageNotificationsEnabled:
          messageNotificationsEnabled ?? this.messageNotificationsEnabled,
      chatSoundsEnabled: chatSoundsEnabled ?? this.chatSoundsEnabled,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      appPinHash: appPinHash ?? this.appPinHash,
      appPinSalt: appPinSalt ?? this.appPinSalt,
      biometricLockEnabled:
          biometricLockEnabled ?? this.biometricLockEnabled,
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
  final bool isVideoCall;
  final bool isCameraOn;
  final bool isFrontCamera;
  final bool isLowBandwidthAudioOnly;
  final int durationSeconds;
  final int packetsSent;
  final int packetsReceived;
  final int videoFramesSent;
  final int videoFramesReceived;
  final String statusNote;
  final bool isMultiHopRelay;
  final int hopCount;
  final bool isPausedForGsmCall;
  final bool isBleFallback;
  final int queueDepth;
  final int queueCapacity;
  final int droppedPackets;
  final bool isGroupCall;
  final String groupId;
  final int maxGroupCallHops;

  const VoiceCallState({
    this.phase = VoiceCallPhase.idle,
    this.callId = '',
    this.peerUsername = '',
    this.peerDisplayName = '',
    this.peerAvatarBase64 = '',
    this.peerIp,
    this.peerUdpPort = 45460,
    this.isMuted = false,
    this.isSpeakerOn = true,
    this.isVideoCall = false,
    this.isCameraOn = true,
    this.isFrontCamera = true,
    this.isLowBandwidthAudioOnly = false,
    this.durationSeconds = 0,
    this.packetsSent = 0,
    this.packetsReceived = 0,
    this.videoFramesSent = 0,
    this.videoFramesReceived = 0,
    this.statusNote = '',
    this.isMultiHopRelay = false,
    this.hopCount = 1,
    this.isPausedForGsmCall = false,
    this.isBleFallback = false,
    this.queueDepth = 0,
    this.queueCapacity = 2,
    this.droppedPackets = 0,
    this.isGroupCall = false,
    this.groupId = '',
    this.maxGroupCallHops = 2,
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
    bool? isVideoCall,
    bool? isCameraOn,
    bool? isFrontCamera,
    bool? isLowBandwidthAudioOnly,
    int? durationSeconds,
    int? packetsSent,
    int? packetsReceived,
    int? videoFramesSent,
    int? videoFramesReceived,
    String? statusNote,
    bool? isMultiHopRelay,
    int? hopCount,
    bool? isPausedForGsmCall,
    bool? isBleFallback,
    int? queueDepth,
    int? queueCapacity,
    int? droppedPackets,
    bool? isGroupCall,
    String? groupId,
    int? maxGroupCallHops,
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
      isVideoCall: isVideoCall ?? this.isVideoCall,
      isCameraOn: isCameraOn ?? this.isCameraOn,
      isFrontCamera: isFrontCamera ?? this.isFrontCamera,
      isLowBandwidthAudioOnly:
          isLowBandwidthAudioOnly ?? this.isLowBandwidthAudioOnly,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      packetsSent: packetsSent ?? this.packetsSent,
      packetsReceived: packetsReceived ?? this.packetsReceived,
      videoFramesSent: videoFramesSent ?? this.videoFramesSent,
      videoFramesReceived: videoFramesReceived ?? this.videoFramesReceived,
      statusNote: statusNote ?? this.statusNote,
      isMultiHopRelay: isMultiHopRelay ?? this.isMultiHopRelay,
      hopCount: hopCount ?? this.hopCount,
      isPausedForGsmCall: isPausedForGsmCall ?? this.isPausedForGsmCall,
      isBleFallback: isBleFallback ?? this.isBleFallback,
      queueDepth: queueDepth ?? this.queueDepth,
      queueCapacity: queueCapacity ?? this.queueCapacity,
      droppedPackets: droppedPackets ?? this.droppedPackets,
      isGroupCall: isGroupCall ?? this.isGroupCall,
      groupId: groupId ?? this.groupId,
      maxGroupCallHops: maxGroupCallHops ?? this.maxGroupCallHops,
    );
  }
}

class MediaSegmentInfo {
  final int segmentIndex;
  final int startByte;
  final int endByte;
  final int sizeBytes;
  final int sentBytes;
  final bool isAlreadySent;
  final bool isPartial;
  final bool selected;

  const MediaSegmentInfo({
    required this.segmentIndex,
    required this.startByte,
    required this.endByte,
    required this.sizeBytes,
    this.sentBytes = 0,
    this.isAlreadySent = false,
    this.isPartial = false,
    this.selected = true,
  });

  String get rangeLabel {
    final startMb = (startByte / (1024 * 1024)).floor();
    final endMb = (endByte / (1024 * 1024)).ceil();
    return 'Part ${segmentIndex + 1}: $startMb–$endMb MB';
  }

  String get statusLabel {
    if (isAlreadySent) return '✓ Already Sent';
    if (isPartial && sentBytes > 0) {
      final resumeMb = (sentBytes / (1024 * 1024)).toStringAsFixed(1);
      return 'Resume from $resumeMb MB';
    }
    return 'Pending';
  }

  MediaSegmentInfo copyWith({bool? selected}) {
    return MediaSegmentInfo(
      segmentIndex: segmentIndex,
      startByte: startByte,
      endByte: endByte,
      sizeBytes: sizeBytes,
      sentBytes: sentBytes,
      isAlreadySent: isAlreadySent,
      isPartial: isPartial,
      selected: selected ?? this.selected,
    );
  }
}

class TransferProgressInfo {
  final String transferId;
  final String fileName;
  final int totalBytes;
  final int transferredBytes;
  final double speedBytesPerSec;
  final bool isOutgoing;
  final bool isPaused;
  final bool isCancelled;
  final String? partialFilePath;
  final int playableBytes;
  final List<int> selectedSegments;

  const TransferProgressInfo({
    required this.transferId,
    this.fileName = '',
    this.totalBytes = 0,
    this.transferredBytes = 0,
    this.speedBytesPerSec = 0.0,
    this.isOutgoing = false,
    this.isPaused = false,
    this.isCancelled = false,
    this.partialFilePath,
    this.playableBytes = 0,
    this.selectedSegments = const [],
  });

  double get progress {
    if (totalBytes <= 0) return 0.0;
    return (transferredBytes / totalBytes).clamp(0.0, 1.0);
  }

  String get percentLabel => '${(progress * 100).round()}%';

  String get speedLabel {
    if (isPaused) return 'Paused';
    if (speedBytesPerSec <= 0) return '...';
    if (speedBytesPerSec >= 1024 * 1024) {
      return '${(speedBytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    return '${(speedBytesPerSec / 1024).toStringAsFixed(0)} KB/s';
  }

  TransferProgressInfo copyWith({
    String? fileName,
    int? totalBytes,
    int? transferredBytes,
    double? speedBytesPerSec,
    bool? isOutgoing,
    bool? isPaused,
    bool? isCancelled,
    String? partialFilePath,
    int? playableBytes,
    List<int>? selectedSegments,
  }) {
    return TransferProgressInfo(
      transferId: transferId,
      fileName: fileName ?? this.fileName,
      totalBytes: totalBytes ?? this.totalBytes,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      isOutgoing: isOutgoing ?? this.isOutgoing,
      isPaused: isPaused ?? this.isPaused,
      isCancelled: isCancelled ?? this.isCancelled,
      partialFilePath: partialFilePath ?? this.partialFilePath,
      playableBytes: playableBytes ?? this.playableBytes,
      selectedSegments: selectedSegments ?? this.selectedSegments,
    );
  }
}

class GpsFix {
  final double lat;
  final double lng;
  final double accuracy;
  final double altitude;
  final double speed;
  final int satellites;
  final int visibleSatellites;
  final String provider;
  final int timestampMs;
  final bool isRelayed;
  final String? relayedFromPeer;
  final bool isCached;

  const GpsFix({
    required this.lat,
    required this.lng,
    this.accuracy = 0.0,
    this.altitude = 0.0,
    this.speed = 0.0,
    this.satellites = 0,
    this.visibleSatellites = 0,
    this.provider = 'gps',
    required this.timestampMs,
    this.isRelayed = false,
    this.relayedFromPeer,
    this.isCached = false,
  });

  bool get isHighPrecision =>
      accuracy > 0 &&
      accuracy <= 15.0 &&
      !lat.isNaN &&
      !lng.isNaN &&
      lat.isFinite &&
      lng.isFinite &&
      (lat.abs() >= 0.0001 || lng.abs() >= 0.0001) &&
      (speed.isNaN || speed.isInfinite || speed.abs() <= 40.0);

  Map<String, double> toSimpleMap() => {
        'lat': lat,
        'lng': lng,
        'accuracy': accuracy,
        'altitude': altitude,
        'speed': speed,
      };

  GpsFix copyWith({
    double? lat,
    double? lng,
    double? accuracy,
    double? altitude,
    double? speed,
    int? satellites,
    int? visibleSatellites,
    String? provider,
    int? timestampMs,
    bool? isRelayed,
    String? relayedFromPeer,
    bool? isCached,
  }) {
    return GpsFix(
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      accuracy: accuracy ?? this.accuracy,
      altitude: altitude ?? this.altitude,
      speed: speed ?? this.speed,
      satellites: satellites ?? this.satellites,
      visibleSatellites: visibleSatellites ?? this.visibleSatellites,
      provider: provider ?? this.provider,
      timestampMs: timestampMs ?? this.timestampMs,
      isRelayed: isRelayed ?? this.isRelayed,
      relayedFromPeer: relayedFromPeer ?? this.relayedFromPeer,
      isCached: isCached ?? this.isCached,
    );
  }

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lng': lng,
        'accuracy': accuracy,
        'altitude': altitude,
        'speed': speed,
        'satellites': satellites,
        'visibleSatellites': visibleSatellites,
        'provider': provider,
        'timestampMs': timestampMs,
        'isRelayed': isRelayed,
        'cached': isCached,
        if (relayedFromPeer != null) 'relayedFromPeer': relayedFromPeer,
      };

  static GpsFix? fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return null;
    final lat = (map['lat'] as num?)?.toDouble();
    final lng = (map['lng'] as num?)?.toDouble();
    if (lat == null ||
        lng == null ||
        lat.isNaN ||
        lng.isNaN ||
        lat.isInfinite ||
        lng.isInfinite ||
        lat.abs() > 90.0 ||
        lng.abs() > 180.0 ||
        (lat.abs() < 0.0001 && lng.abs() < 0.0001)) {
      return null;
    }
    return GpsFix(
      lat: lat,
      lng: lng,
      accuracy: (map['accuracy'] as num?)?.toDouble() ?? 0.0,
      altitude: (map['altitude'] as num?)?.toDouble() ?? 0.0,
      speed: (map['speed'] as num?)?.toDouble() ?? 0.0,
      satellites: (map['satellites'] as num?)?.toInt() ?? 0,
      visibleSatellites: (map['visibleSatellites'] as num?)?.toInt() ?? 0,
      provider: (map['provider'] as String?) ?? 'gps',
      timestampMs: (map['timestampMs'] as num?)?.toInt() ??
          (map['timestamp'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      isRelayed: (map['isRelayed'] as bool?) ?? false,
      relayedFromPeer: map['relayedFromPeer'] as String?,
      isCached: (map['cached'] as bool?) ?? (map['isCached'] as bool?) ?? false,
    );
  }
}

class BreadcrumbPoint {
  final double lat;
  final double lng;
  final double accuracy;
  final int timestampMs;

  const BreadcrumbPoint({
    required this.lat,
    required this.lng,
    this.accuracy = 0.0,
    required this.timestampMs,
  });

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lng': lng,
        'accuracy': accuracy,
        'timestampMs': timestampMs,
      };

  static BreadcrumbPoint? fromJson(Map<String, dynamic> json) {
    final lat = (json['lat'] as num?)?.toDouble();
    final lng = (json['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    return BreadcrumbPoint(
      lat: lat,
      lng: lng,
      accuracy: (json['accuracy'] as num?)?.toDouble() ?? 0.0,
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class SosAlertInfo {
  final String alertId;
  final String senderUsername;
  final String senderDisplayName;
  final String senderAvatarBase64;
  final String senderPublicKeyBase64;
  final String message;
  final double lat;
  final double lng;
  final double accuracy;
  final double altitude;
  final int batteryPercent;
  final int timestampMs;
  final String viaPath;
  final int hopCount;
  final SosScope sosScope;
  final List<String> targetFriendIds;
  final bool isMuted;
  final bool isSelf;

  const SosAlertInfo({
    required this.alertId,
    required this.senderUsername,
    required this.senderDisplayName,
    this.senderAvatarBase64 = '',
    this.senderPublicKeyBase64 = '',
    this.message = 'Emergency SOS Alert!',
    required this.lat,
    required this.lng,
    this.accuracy = 0.0,
    this.altitude = 0.0,
    this.batteryPercent = 100,
    required this.timestampMs,
    this.viaPath = '',
    this.hopCount = 1,
    this.sosScope = SosScope.friendsOnly,
    this.targetFriendIds = const [],
    this.isMuted = false,
    this.isSelf = false,
  });

  bool get isPublicSos => sosScope == SosScope.publicAll;
  bool get hasValidCoordinates => lat != 0.0 || lng != 0.0;

  String get shortTag => IdentityTagHelper.shortHexTag(
        publicKeyBase64: senderPublicKeyBase64,
        username: senderUsername,
      );

  String get taggedDisplayName => IdentityTagHelper.formatTaggedName(
        senderDisplayName,
        tag: shortTag,
      );

  SosAlertInfo copyWith({
    String? message,
    double? lat,
    double? lng,
    double? accuracy,
    double? altitude,
    int? batteryPercent,
    int? timestampMs,
    String? viaPath,
    int? hopCount,
    SosScope? sosScope,
    List<String>? targetFriendIds,
    bool? isMuted,
  }) {
    return SosAlertInfo(
      alertId: alertId,
      senderUsername: senderUsername,
      senderDisplayName: senderDisplayName,
      senderAvatarBase64: senderAvatarBase64,
      senderPublicKeyBase64: senderPublicKeyBase64,
      message: message ?? this.message,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      accuracy: accuracy ?? this.accuracy,
      altitude: altitude ?? this.altitude,
      batteryPercent: batteryPercent ?? this.batteryPercent,
      timestampMs: timestampMs ?? this.timestampMs,
      viaPath: viaPath ?? this.viaPath,
      hopCount: hopCount ?? this.hopCount,
      sosScope: sosScope ?? this.sosScope,
      targetFriendIds: targetFriendIds ?? this.targetFriendIds,
      isMuted: isMuted ?? this.isMuted,
      isSelf: isSelf,
    );
  }
}

class RadarPeerPin {
  final String username;
  final String displayName;
  final String avatarBase64;
  final String publicKeyBase64;
  final double lat;
  final double lng;
  final double accuracy;
  final double altitude;
  final int lastSeenMs;
  final bool isOnline;
  final bool isSos;
  final String? viaPeerName;
  final int hopCount;
  final int? batteryPercent;

  const RadarPeerPin({
    required this.username,
    required this.displayName,
    this.avatarBase64 = '',
    this.publicKeyBase64 = '',
    required this.lat,
    required this.lng,
    this.accuracy = 0.0,
    this.altitude = 0.0,
    required this.lastSeenMs,
    this.isOnline = true,
    this.isSos = false,
    this.viaPeerName,
    this.hopCount = 1,
    this.batteryPercent,
  });

  String get shortTag => IdentityTagHelper.shortHexTag(
        publicKeyBase64: publicKeyBase64,
        username: username,
      );

  String get taggedDisplayName => username == '_focused_target'
      ? displayName
      : IdentityTagHelper.formatTaggedName(
          displayName,
          tag: shortTag,
        );

  RadarPeerPin copyWith({
    String? displayName,
    String? avatarBase64,
    String? publicKeyBase64,
    double? lat,
    double? lng,
    double? accuracy,
    double? altitude,
    int? lastSeenMs,
    bool? isOnline,
    bool? isSos,
    String? viaPeerName,
    int? hopCount,
    int? batteryPercent,
  }) {
    return RadarPeerPin(
      username: username,
      displayName: displayName ?? this.displayName,
      avatarBase64: avatarBase64 ?? this.avatarBase64,
      publicKeyBase64: publicKeyBase64 ?? this.publicKeyBase64,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      accuracy: accuracy ?? this.accuracy,
      altitude: altitude ?? this.altitude,
      lastSeenMs: lastSeenMs ?? this.lastSeenMs,
      isOnline: isOnline ?? this.isOnline,
      isSos: isSos ?? this.isSos,
      viaPeerName: viaPeerName ?? this.viaPeerName,
      hopCount: hopCount ?? this.hopCount,
      batteryPercent: batteryPercent ?? this.batteryPercent,
    );
  }
}

class BlockedPeer {
  final String ownerUsername;
  final String blockedUsername;
  final String displayName;
  final int blockedAtMs;

  const BlockedPeer({
    required this.ownerUsername,
    required this.blockedUsername,
    this.displayName = '',
    required this.blockedAtMs,
  });

  Map<String, Object?> toDb() => {
        'owner_username': ownerUsername,
        'blocked_username': blockedUsername,
        'display_name': displayName,
        'blocked_at_ms': blockedAtMs,
      };

  factory BlockedPeer.fromDb(Map<String, Object?> map) => BlockedPeer(
        ownerUsername: map['owner_username'] as String,
        blockedUsername: map['blocked_username'] as String,
        displayName: (map['display_name'] as String?) ?? '',
        blockedAtMs: (map['blocked_at_ms'] as int?) ?? 0,
      );
}


