import 'dart:collection';
import 'dart:convert';
import '../models/mesh_models.dart';

class DirectLinkPeer {
  final String linkId;
  final String username;
  final String displayName;
  final String publicKeyBase64;
  final String avatarBase64;
  final String? ipAddress;

  const DirectLinkPeer({
    required this.linkId,
    required this.username,
    required this.displayName,
    required this.publicKeyBase64,
    this.avatarBase64 = '',
    this.ipAddress,
  });
}

class BufferedRelayPacket {
  final MeshPacket packet;
  final String receivedFromLinkId;
  final int storedAtMs;

  const BufferedRelayPacket({
    required this.packet,
    required this.receivedFromLinkId,
    required this.storedAtMs,
  });
}

class RouteInvalidationResult {
  final MeshRouteEntry? promotedBackup;
  final bool needsRouteDiscovery;

  const RouteInvalidationResult({
    this.promotedBackup,
    required this.needsRouteDiscovery,
  });
}

sealed class MeshRoutingDecision {}

class DuplicateDroppedDecision extends MeshRoutingDecision {}

class HelloProcessedDecision extends MeshRoutingDecision {
  final List<MeshRouteEntry> activeRoutes;
  final bool topologyChanged;
  HelloProcessedDecision(this.activeRoutes, this.topologyChanged);
}

class DeliverToLocalDecision extends MeshRoutingDecision {
  final MeshPacket packet;
  final bool shouldRelayBroadcast;
  DeliverToLocalDecision(this.packet, {this.shouldRelayBroadcast = false});
}

class ForwardPacketDecision extends MeshRoutingDecision {
  final MeshPacket forwardedPacket;
  final List<String> targetLinkIds;
  ForwardPacketDecision(this.forwardedPacket, this.targetLinkIds);
}

class RelayBlockedDecision extends MeshRoutingDecision {
  final String reason;
  final bool storedForForward;
  final String? missingRouteTargetPeerId;
  RelayBlockedDecision(
    this.reason, {
    this.storedForForward = false,
    this.missingRouteTargetPeerId,
  });
}

/// Decentralized Wi-Fi + BLE Mesh Router (up to 12 hops / 1 km+ range):
/// - O(1) fixed-capacity ring-buffer LRU cache of seen PacketIDs (max 2,000 entries).
/// - AODV-inspired on-demand ROUTE_REQ / ROUTE_REP / ROUTE_ERR route discovery.
/// - Live routing table (primary + backup paths) with targeted unicast forwarding
///   and automatic self-healing failover.
class MeshRouter {
  final int maxSeenPackets;
  final int maxRelayBuffer;
  static const int maxHeavyMediaHops = 2;
  static const int maxSupportedHops = MeshPacket.defaultHopLimit; // 12
  static const int seenPacketTtlMs = 90 * 1000;
  static const int routeStaleTtlMs = 60 * 1000;
  static const int routeReqCooldownMs = 3000;

  final Map<String, DirectLinkPeer> _directLinks = {};
  final Map<String, MeshRouteEntry> _routes = {};
  final Map<String, List<MeshRouteEntry>> _backupRoutes = {};
  final Map<String, int> _lastRouteReqMs = {};
  final ListQueue<BufferedRelayPacket> _relayBuffer = ListQueue();

  // O(1) fixed-capacity circular ring buffer + lookup map (zero removeWhere scans).
  late final List<String?> _seenRing =
      List<String?>.filled(maxSeenPackets, null);
  final Map<String, int> _seenTimestamps = <String, int>{};
  int _seenCursor = 0;

  MeshRouter({this.maxSeenPackets = 2000, this.maxRelayBuffer = 120});

  List<DirectLinkPeer> get directLinks => _directLinks.values.toList();
  List<MeshRouteEntry> get allRoutes => _routes.values.toList();
  MeshRouteEntry? getRoute(String peerId) =>
      _routes[peerId.trim().toLowerCase()] ?? _routes[peerId];
  List<MeshRouteEntry> getBackupRoutes(String peerId) => List.unmodifiable(
        _backupRoutes[peerId.trim().toLowerCase()] ?? const [],
      );
  int get seenCacheSize => _seenTimestamps.length;
  int get seenCacheCapacity => maxSeenPackets;
  int get relayBufferSize => _relayBuffer.length;

  static bool isHeavyMediaPacket(MeshPacketType type) {
    return type == MeshPacketType.fileStart ||
        type == MeshPacketType.fileChunk ||
        type == MeshPacketType.videoStart ||
        type == MeshPacketType.videoChunk;
  }

  static bool isPriorityControlOrChat(MeshPacketType type) {
    return type == MeshPacketType.sosAlert ||
        type == MeshPacketType.sosStop ||
        type == MeshPacketType.text ||
        type == MeshPacketType.groupMsg ||
        type == MeshPacketType.presence ||
        type == MeshPacketType.presencePing ||
        type == MeshPacketType.routeReq ||
        type == MeshPacketType.routeRep ||
        type == MeshPacketType.routeErr ||
        type == MeshPacketType.pingCheck ||
        type == MeshPacketType.ack ||
        type == MeshPacketType.msgRead;
  }

  static bool isBroadcastOrGroupType(MeshPacket packet) {
    return packet.receiverId == MeshPacket.broadcastTarget ||
        packet.receiverId == 'ALL' ||
        packet.type == MeshPacketType.presence ||
        packet.type == MeshPacketType.presencePing ||
        packet.type == MeshPacketType.routeReq ||
        packet.type == MeshPacketType.groupCreate ||
        packet.type == MeshPacketType.groupMsg ||
        packet.type == MeshPacketType.storyPost ||
        packet.type == MeshPacketType.storyView ||
        packet.type == MeshPacketType.peerGpsSync ||
        packet.type == MeshPacketType.sosAlert ||
        packet.type == MeshPacketType.sosStop;
  }

  void markPacketSeenLocally(String packetId) {
    _recordSeen(packetId);
  }

  void _recordSeen(String packetId) {
    if (packetId.isEmpty || maxSeenPackets <= 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_seenTimestamps.containsKey(packetId)) {
      _seenTimestamps[packetId] = now;
      return;
    }
    final evicted = _seenRing[_seenCursor];
    if (evicted != null) {
      _seenTimestamps.remove(evicted);
    }
    _seenRing[_seenCursor] = packetId;
    _seenTimestamps[packetId] = now;
    _seenCursor = (_seenCursor + 1) % maxSeenPackets;
  }

  bool hasSeenRecently(String packetId) {
    final ts = _seenTimestamps[packetId];
    if (ts == null) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - ts > seenPacketTtlMs) {
      _seenTimestamps.remove(packetId);
      return false;
    }
    return true;
  }

  bool isRouteStaleOrMissing(String peerId, {int maxAgeMs = 15000}) {
    final norm = peerId.trim().toLowerCase();
    final route = _routes[norm];
    if (route == null) return true;
    final linkAlive = _directLinks.containsKey(route.nextHopLinkId);
    if (!linkAlive && !route.nextHopLinkId.startsWith('ble:')) {
      return true;
    }
    if (route.lastUpdatedMs <= 0) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    return now - route.lastUpdatedMs > maxAgeMs;
  }

  bool shouldBroadcastRouteReq(String targetPeerId, {bool force = false}) {
    final norm = targetPeerId.trim().toLowerCase();
    if (norm.isEmpty || norm == MeshPacket.broadcastTarget || norm == 'all') {
      return false;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = _lastRouteReqMs[norm] ?? 0;
    if (!force && now - last < routeReqCooldownMs) {
      return false;
    }
    _lastRouteReqMs[norm] = now;
    return true;
  }

  void upsertDiscoveredRoute(MeshRouteEntry candidate) {
    final norm = candidate.peerId.trim().toLowerCase();
    if (norm.isEmpty) return;
    final normalizedCandidate = MeshRouteEntry(
      peerId: norm,
      displayName: candidate.displayName.isNotEmpty
          ? candidate.displayName
          : norm,
      publicKeyBase64: candidate.publicKeyBase64,
      avatarBase64: candidate.avatarBase64,
      nextHopLinkId: candidate.nextHopLinkId,
      nextHopPeerId: candidate.nextHopPeerId.trim().toLowerCase(),
      viaNodeName: candidate.viaNodeName,
      hopCount: candidate.hopCount.clamp(1, maxSupportedHops),
      isDirect: candidate.isDirect,
      ipAddress: candidate.ipAddress,
      pathTrace: candidate.pathTrace,
      lastUpdatedMs: candidate.lastUpdatedMs > 0
          ? candidate.lastUpdatedMs
          : DateTime.now().millisecondsSinceEpoch,
    );

    final list = _backupRoutes.putIfAbsent(norm, () => <MeshRouteEntry>[]);
    list.removeWhere(
      (r) =>
          r.nextHopLinkId == normalizedCandidate.nextHopLinkId &&
          r.effectiveNextHopPeerId == normalizedCandidate.effectiveNextHopPeerId,
    );
    list.add(normalizedCandidate);
    list.sort((a, b) {
      final hopCmp = a.hopCount.compareTo(b.hopCount);
      if (hopCmp != 0) return hopCmp;
      return b.lastUpdatedMs.compareTo(a.lastUpdatedMs);
    });
    if (list.length > 4) {
      list.removeRange(4, list.length);
    }

    final current = _routes[norm];
    if (current == null ||
        normalizedCandidate.hopCount < current.hopCount ||
        (normalizedCandidate.hopCount == current.hopCount &&
            (normalizedCandidate.isDirect || !current.isDirect)) ||
        current.nextHopLinkId == normalizedCandidate.nextHopLinkId) {
      _routes[norm] = normalizedCandidate;
    }
  }

  RouteInvalidationResult invalidateRoute({
    required String destinationPeerId,
    String? brokenNextHopPeerId,
    String? brokenLinkId,
  }) {
    final normDest = destinationPeerId.trim().toLowerCase();
    final normBrokenNext = brokenNextHopPeerId?.trim().toLowerCase();
    final candidates = _backupRoutes[normDest];
    if (candidates != null) {
      candidates.removeWhere((r) {
        final matchLink = brokenLinkId != null && r.nextHopLinkId == brokenLinkId;
        final matchNext = normBrokenNext != null &&
            normBrokenNext.isNotEmpty &&
            r.effectiveNextHopPeerId == normBrokenNext;
        return matchLink || matchNext || (brokenLinkId == null && normBrokenNext == null);
      });
    }

    final current = _routes[normDest];
    if (current != null) {
      final matchLink = brokenLinkId != null && current.nextHopLinkId == brokenLinkId;
      final matchNext = normBrokenNext != null &&
          normBrokenNext.isNotEmpty &&
          current.effectiveNextHopPeerId == normBrokenNext;
      if (matchLink || matchNext || (brokenLinkId == null && normBrokenNext == null)) {
        _routes.remove(normDest);
      }
    }

    MeshRouteEntry? promoted;
    if (_routes[normDest] == null && candidates != null && candidates.isNotEmpty) {
      for (final backup in candidates) {
        if (_directLinks.containsKey(backup.nextHopLinkId) ||
            backup.nextHopLinkId.startsWith('ble:')) {
          _routes[normDest] = backup;
          promoted = backup;
          break;
        }
      }
    }

    return RouteInvalidationResult(
      promotedBackup: promoted,
      needsRouteDiscovery: _routes[normDest] == null,
    );
  }

  List<MeshRouteEntry> unregisterLink(String linkId) {
    final removedDirect = _directLinks.remove(linkId);
    final affectedPeers = <String>{
      if (removedDirect != null) removedDirect.username.toLowerCase(),
    };
    for (final e in _routes.entries) {
      if (e.value.nextHopLinkId == linkId) {
        affectedPeers.add(e.key);
      }
    }
    for (final target in affectedPeers) {
      invalidateRoute(
        destinationPeerId: target,
        brokenLinkId: linkId,
      );
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final direct in _directLinks.values) {
      upsertDiscoveredRoute(
        MeshRouteEntry(
          peerId: direct.username,
          displayName: direct.displayName,
          publicKeyBase64: direct.publicKeyBase64,
          avatarBase64: direct.avatarBase64,
          nextHopLinkId: direct.linkId,
          nextHopPeerId: direct.username,
          hopCount: 1,
          isDirect: true,
          ipAddress: direct.ipAddress,
          pathTrace: [direct.displayName],
          lastUpdatedMs: nowMs,
        ),
      );
    }
    return _routes.values.toList();
  }

  List<String> unregisterPeer(String username) {
    final norm = username.trim().toLowerCase();
    final removedLinkIds = _directLinks.values
        .where((d) => d.username.toLowerCase() == norm)
        .map((d) => d.linkId)
        .toList();
    for (final linkId in removedLinkIds) {
      _directLinks.remove(linkId);
      final affected = _routes.entries
          .where((e) => e.value.nextHopLinkId == linkId)
          .map((e) => e.key)
          .toList();
      for (final target in affected) {
        invalidateRoute(destinationPeerId: target, brokenLinkId: linkId);
      }
    }
    _routes.remove(norm);
    _backupRoutes.remove(norm);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final direct in _directLinks.values) {
      upsertDiscoveredRoute(
        MeshRouteEntry(
          peerId: direct.username,
          displayName: direct.displayName,
          publicKeyBase64: direct.publicKeyBase64,
          avatarBase64: direct.avatarBase64,
          nextHopLinkId: direct.linkId,
          nextHopPeerId: direct.username,
          hopCount: 1,
          isDirect: true,
          ipAddress: direct.ipAddress,
          pathTrace: [direct.displayName],
          lastUpdatedMs: nowMs,
        ),
      );
    }
    return removedLinkIds;
  }

  MeshPacket buildHelloPacket({
    required String localUsername,
    required String localDisplayName,
    required String localPublicKey,
    String localAvatarBase64 = '',
    required String? localIp,
    required int hopLimit,
    int maxRoutesToAdvertise = 40,
  }) {
    final candidates = _routes.values
        .where((r) => r.peerId != localUsername && r.hopCount < hopLimit)
        .toList()
      ..sort((a, b) => a.hopCount.compareTo(b.hopCount));
    final trimmed = candidates.length > maxRoutesToAdvertise
        ? candidates.sublist(0, maxRoutesToAdvertise)
        : candidates;
    final omitAvatars = trimmed.length > 15;
    final advertised = trimmed
        .map(
          (r) => RouteAdvertisement(
            peerId: r.peerId,
            displayName: r.displayName,
            publicKeyBase64: r.publicKeyBase64,
            avatarBase64: omitAvatars ? '' : r.avatarBase64,
            hopsAway: r.hopCount,
            viaNodeName: localDisplayName,
            ipAddress: r.ipAddress,
            pathTrace: r.pathTrace,
          ),
        )
        .toList();

    return MeshPacket(
      type: MeshPacketType.hello,
      senderId: localUsername,
      senderName: localDisplayName,
      senderPublicKey: localPublicKey,
      senderAvatarBase64: localAvatarBase64,
      receiverId: MeshPacket.broadcastTarget,
      hopCount: 0,
      maxHops: 1,
      visitedNodes: [localUsername],
      pathTrace: [localDisplayName],
      senderIp: localIp,
      routes: advertised,
    );
  }

  MeshPacket buildRouteReqPacket({
    required String localUsername,
    required String localDisplayName,
    required String localPublicKey,
    String localAvatarBase64 = '',
    required String targetPeerId,
    required String? localIp,
    int hopLimit = maxSupportedHops,
  }) {
    final normTarget = targetPeerId.trim().toLowerCase();
    final packet = MeshPacket(
      type: MeshPacketType.routeReq,
      senderId: localUsername,
      senderName: localDisplayName,
      senderPublicKey: localPublicKey,
      senderAvatarBase64: localAvatarBase64,
      receiverId: normTarget,
      hopCount: 0,
      maxHops: hopLimit.clamp(1, maxSupportedHops),
      visitedNodes: [localUsername],
      pathTrace: [localDisplayName],
      senderIp: localIp,
      metadataJson: jsonEncode({
        'originId': localUsername,
        'targetId': normTarget,
        'reverseIds': [localUsername],
        'hopCount': 0,
      }),
    );
    _recordSeen(packet.packetId);
    return packet;
  }

  /// Resolves outbound TCP link IDs.
  /// - For targeted unicast destinations, returns strictly the best single `nextHopLinkId`
  ///   (promoting a healthy backup route if the primary link disappeared)—never flooding!
  /// - For broadcast (`*` / `ALL`), returns all active direct links excluding `excludeLinkId`
  ///   and nodes already present in `visitedNodes`.
  List<String> resolveOutboundLinks({
    required String targetPeerId,
    String? excludeLinkId,
    Set<String> visitedNodes = const {},
  }) {
    final normTarget = targetPeerId.trim().toLowerCase();
    if (normTarget.isNotEmpty &&
        normTarget != MeshPacket.broadcastTarget &&
        normTarget != 'all') {
      final knownRoute = _routes[normTarget];
      if (knownRoute != null && knownRoute.nextHopLinkId != excludeLinkId) {
        final nextPeer = _directLinks[knownRoute.nextHopLinkId];
        if (nextPeer != null &&
            !visitedNodes.contains(nextPeer.username.toLowerCase())) {
          return [knownRoute.nextHopLinkId];
        }
      }
      final backups = _backupRoutes[normTarget];
      if (backups != null && backups.isNotEmpty) {
        for (final backup in backups) {
          if (backup.nextHopLinkId == excludeLinkId) continue;
          final nextPeer = _directLinks[backup.nextHopLinkId];
          if (nextPeer != null &&
              !visitedNodes.contains(nextPeer.username.toLowerCase())) {
            _routes[normTarget] = backup;
            return [backup.nextHopLinkId];
          }
        }
      }
      // Strictly no flooding for unicast destinations without a cached route.
      return const [];
    }

    return _directLinks.values
        .where(
          (p) =>
              p.linkId != excludeLinkId &&
              !visitedNodes.contains(p.username.toLowerCase()),
        )
        .map((p) => p.linkId)
        .toList();
  }

  List<MeshPacket> drainStoreAndForwardForNewLink(String newLinkId) {
    final peer = _directLinks[newLinkId];
    if (peer == null) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    final eligible = <MeshPacket>[];
    final retained = <BufferedRelayPacket>[];

    for (final buffered in _relayBuffer) {
      if (now - buffered.storedAtMs > 5 * 60 * 1000) {
        continue;
      }
      final target = buffered.packet.receiverId.trim().toLowerCase();
      final route = _routes[target];
      final routedHere = route != null && route.nextHopLinkId == newLinkId;
      final isDirectToPeer = target == peer.username.toLowerCase();
      final isBroadcast = isBroadcastOrGroupType(buffered.packet);

      if (buffered.receivedFromLinkId != newLinkId &&
          !buffered.packet.visitedNodes.contains(peer.username) &&
          (isDirectToPeer || routedHere || isBroadcast)) {
        eligible.add(buffered.packet);
      } else {
        retained.add(buffered);
      }
    }
    _relayBuffer
      ..clear()
      ..addAll(retained);
    return eligible;
  }

  List<MeshPacket> drainStoreAndForwardForPeer(String targetPeerId) {
    final norm = targetPeerId.trim().toLowerCase();
    final route = _routes[norm];
    if (route == null) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    final eligible = <MeshPacket>[];
    final retained = <BufferedRelayPacket>[];
    for (final buffered in _relayBuffer) {
      if (now - buffered.storedAtMs > 5 * 60 * 1000) {
        continue;
      }
      if (buffered.packet.receiverId.trim().toLowerCase() == norm) {
        eligible.add(buffered.packet);
      } else {
        retained.add(buffered);
      }
    }
    _relayBuffer
      ..clear()
      ..addAll(retained);
    return eligible;
  }

  void _enqueueRelayBuffer(BufferedRelayPacket entry) {
    while (_relayBuffer.length >= maxRelayBuffer) {
      BufferedRelayPacket? evictTarget;
      for (final item in _relayBuffer) {
        if (!isPriorityControlOrChat(item.packet.type)) {
          evictTarget = item;
          break;
        }
      }
      if (evictTarget != null) {
        _relayBuffer.remove(evictTarget);
      } else {
        _relayBuffer.removeFirst();
      }
    }
    _relayBuffer.addLast(entry);
  }

  Map<String, dynamic> _decodeMeta(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {}
    return const {};
  }

  void _cacheRouteFromRouteRep(
    String fromLinkId,
    MeshPacket packet,
    String localUsername,
  ) {
    final meta = _decodeMeta(packet.metadataJson);
    final targetId =
        ((meta['targetId'] as String?) ?? packet.senderId).trim().toLowerCase();
    final targetName =
        (meta['targetName'] as String?) ?? packet.senderName;
    final targetPubKey =
        (meta['targetPublicKey'] as String?) ?? packet.senderPublicKey;
    final targetAvatar =
        (meta['targetAvatarBase64'] as String?) ?? packet.senderAvatarBase64;
    final targetIp = meta['targetIp'] as String? ?? packet.senderIp;
    final forwardTrace = (meta['forwardTrace'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();

    final directPeer = _directLinks[fromLinkId];
    final nextHopPeerId =
        directPeer?.username.toLowerCase() ?? packet.senderId.toLowerCase();
    final nextHopDisplay = directPeer?.displayName ?? packet.senderName;

    if (targetId.isNotEmpty && targetId != localUsername.toLowerCase()) {
      final trace = forwardTrace.isNotEmpty
          ? forwardTrace
          : packet.effectivePathTrace;
      upsertDiscoveredRoute(
        MeshRouteEntry(
          peerId: targetId,
          displayName: targetName.isNotEmpty ? targetName : targetId,
          publicKeyBase64: targetPubKey,
          avatarBase64: targetAvatar,
          nextHopLinkId: fromLinkId,
          nextHopPeerId: nextHopPeerId,
          viaNodeName: packet.hopsTraversed <= 1 ? null : nextHopDisplay,
          hopCount: packet.hopsTraversed.clamp(1, maxSupportedHops),
          isDirect: packet.hopsTraversed <= 1 && directPeer != null && targetId == nextHopPeerId,
          ipAddress: packet.hopsTraversed <= 1 ? targetIp : null,
          pathTrace: trace,
          lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
  }

  MeshRoutingDecision handleIncomingPacket({
    required String fromLinkId,
    required MeshPacket packet,
    required String localUsername,
    required bool meshExtenderEnabled,
    required bool canRelayForBattery,
    int maxConfiguredHops = maxSupportedHops,
  }) {
    final normLocal = localUsername.trim().toLowerCase();
    final normReceiver = packet.receiverId.trim().toLowerCase();

    if (packet.type == MeshPacketType.hello) {
      return _processHello(fromLinkId, packet, normLocal, maxConfiguredHops);
    }

    if (packet.type != MeshPacketType.voicePcm &&
        packet.type != MeshPacketType.videoFrame &&
        packet.type != MeshPacketType.typing) {
      if (hasSeenRecently(packet.packetId)) {
        return DuplicateDroppedDecision();
      }
      _recordSeen(packet.packetId);
    }

    // Handle route discovery & presence learning even on intermediate hops.
    if (packet.type == MeshPacketType.routeRep) {
      _cacheRouteFromRouteRep(fromLinkId, packet, normLocal);
      if (normReceiver == normLocal) {
        return DeliverToLocalDecision(packet);
      }
      final meta = _decodeMeta(packet.metadataJson);
      final reverseQueue = (meta['reverseQueue'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
      if (reverseQueue.isNotEmpty && reverseQueue.last == normLocal) {
        reverseQueue.removeLast();
      }
      final nextReversePeer =
          reverseQueue.isNotEmpty ? reverseQueue.last : normReceiver;

      final effectiveMax = packet.maxHops < maxConfiguredHops
          ? packet.maxHops
          : maxConfiguredHops;
      if (packet.hopCount >= effectiveMax ||
          packet.visitedNodes.contains(localUsername)) {
        return RelayBlockedDecision('ROUTE_REP hop limit / loop');
      }

      final updatedVisited = [...packet.visitedNodes, localUsername];
      final updatedTrace = [...packet.effectivePathTrace];
      if (updatedTrace.isEmpty ||
          updatedTrace.last.toLowerCase() != normLocal) {
        updatedTrace.add(localUsername);
      }

      final updatedMeta = Map<String, dynamic>.from(meta);
      updatedMeta['reverseQueue'] = reverseQueue;

      final forwarded = packet.copyWith(
        hopCount: packet.hopCount + 1,
        visitedNodes: updatedVisited,
        pathTrace: updatedTrace,
        metadataJson: jsonEncode(updatedMeta),
      );
      final targets = resolveOutboundLinks(
        targetPeerId: nextReversePeer,
        excludeLinkId: fromLinkId,
        visitedNodes: updatedVisited.toSet(),
      );
      if (targets.isEmpty) {
        return RelayBlockedDecision(
          'No reverse link for ROUTE_REP -> $nextReversePeer',
        );
      }
      return ForwardPacketDecision(forwarded, targets);
    }

    if (packet.type == MeshPacketType.routeErr) {
      final meta = _decodeMeta(packet.metadataJson);
      final brokenDest = (meta['targetId'] as String? ?? '').trim().toLowerCase();
      final brokenNext = (meta['brokenNextHop'] as String? ?? '').trim().toLowerCase();
      if (brokenDest.isNotEmpty) {
        invalidateRoute(
          destinationPeerId: brokenDest,
          brokenNextHopPeerId: brokenNext.isNotEmpty ? brokenNext : null,
          brokenLinkId: fromLinkId,
        );
      }
      if (normReceiver == normLocal || normReceiver == MeshPacket.broadcastTarget) {
        return DeliverToLocalDecision(packet);
      }
      if (packet.visitedNodes.contains(localUsername) ||
          packet.hopCount >= maxConfiguredHops) {
        return RelayBlockedDecision('ROUTE_ERR loop/TTL');
      }
      final updatedVisited = [...packet.visitedNodes, localUsername];
      final forwarded = packet.copyWith(
        hopCount: packet.hopCount + 1,
        visitedNodes: updatedVisited,
      );
      final targets = resolveOutboundLinks(
        targetPeerId: normReceiver,
        excludeLinkId: fromLinkId,
        visitedNodes: updatedVisited.toSet(),
      );
      if (targets.isEmpty) {
        return DeliverToLocalDecision(packet);
      }
      return ForwardPacketDecision(forwarded, targets);
    }

    if (packet.type == MeshPacketType.routeReq) {
      final meta = _decodeMeta(packet.metadataJson);
      final targetId =
          ((meta['targetId'] as String?) ?? normReceiver).trim().toLowerCase();
      final originId =
          ((meta['originId'] as String?) ?? packet.senderId).trim().toLowerCase();
      // Cache reverse path back toward originId via fromLinkId
      final directFrom = _directLinks[fromLinkId];
      if (originId.isNotEmpty && originId != normLocal) {
        upsertDiscoveredRoute(
          MeshRouteEntry(
            peerId: originId,
            displayName: packet.senderName.isNotEmpty ? packet.senderName : originId,
            publicKeyBase64: packet.senderPublicKey,
            avatarBase64: packet.senderAvatarBase64,
            nextHopLinkId: fromLinkId,
            nextHopPeerId: directFrom?.username ?? packet.senderId,
            viaNodeName: packet.hopsTraversed <= 1
                ? null
                : (directFrom?.displayName ?? packet.senderName),
            hopCount: packet.hopsTraversed.clamp(1, maxSupportedHops),
            isDirect: packet.hopsTraversed <= 1 &&
                directFrom != null &&
                directFrom.username.toLowerCase() == originId,
            ipAddress: packet.hopsTraversed <= 1 ? packet.senderIp : null,
            pathTrace: packet.effectivePathTrace,
            lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }

      if (targetId == normLocal) {
        return DeliverToLocalDecision(packet);
      }
      final cachedBridge = _routes[targetId];
      if (cachedBridge != null &&
          cachedBridge.nextHopLinkId != fromLinkId &&
          !packet.visitedNodes.contains(cachedBridge.effectiveNextHopPeerId)) {
        final effectiveMax = packet.maxHops < maxConfiguredHops
            ? packet.maxHops
            : maxConfiguredHops;
        if (packet.hopsTraversed + cachedBridge.hopCount <= effectiveMax) {
          // Bridge node can answer ROUTE_REQ on behalf of targetId without flooding further.
          return DeliverToLocalDecision(packet);
        }
      }
      // Otherwise relay ROUTE_REQ broadcast onward below.
    }

    final isBroadcastOrGroup = isBroadcastOrGroupType(packet);

    if (normReceiver == normLocal) {
      return DeliverToLocalDecision(packet);
    }

    if (!meshExtenderEnabled) {
      return isBroadcastOrGroup
          ? DeliverToLocalDecision(packet)
          : RelayBlockedDecision('Mesh Signal Extender OFF');
    }
    if (!canRelayForBattery) {
      return isBroadcastOrGroup
          ? DeliverToLocalDecision(packet)
          : RelayBlockedDecision('Battery saver threshold active');
    }

    final heavyMedia = isHeavyMediaPacket(packet.type);
    final hasTargetedUnicastRoute =
        !isBroadcastOrGroup && _routes.containsKey(normReceiver);
    var effectiveMax =
        packet.maxHops < maxConfiguredHops ? packet.maxHops : maxConfiguredHops;
    // Allow cached unicast media transfer across multi-hop route; keep flooded heavy media capped at 2 hops.
    if (heavyMedia && !hasTargetedUnicastRoute && effectiveMax > maxHeavyMediaHops) {
      effectiveMax = maxHeavyMediaHops;
    }

    if (packet.hopCount >= effectiveMax) {
      return isBroadcastOrGroup
          ? DeliverToLocalDecision(packet)
          : RelayBlockedDecision(
              heavyMedia
                  ? 'Heavy media limited to <=2 hops'
                  : 'HopCount TTL expired',
            );
    }

    if (heavyMedia && !isBroadcastOrGroup && !hasTargetedUnicastRoute) {
      return RelayBlockedDecision(
        'Heavy media requires cached route (>2 hop limit for unrouted flood)',
      );
    }

    if (packet.visitedNodes.contains(localUsername)) {
      return DuplicateDroppedDecision();
    }

    final nextHop = packet.hopCount + 1;
    final updatedVisited = [...packet.visitedNodes, localUsername];
    final updatedTrace = [...packet.effectivePathTrace];
    if (packet.type == MeshPacketType.routeReq ||
        packet.type == MeshPacketType.presence ||
        packet.type == MeshPacketType.presencePing) {
      if (updatedTrace.isEmpty ||
          updatedTrace.last.toLowerCase() != normLocal) {
        updatedTrace.add(localUsername);
      }
    }
    final forwarded = packet.copyWith(
      hopCount: nextHop,
      visitedNodes: updatedVisited,
      pathTrace: updatedTrace,
    );
    final targets = resolveOutboundLinks(
      targetPeerId: isBroadcastOrGroup
          ? MeshPacket.broadcastTarget
          : normReceiver,
      excludeLinkId: fromLinkId,
      visitedNodes: updatedVisited.map((e) => e.toLowerCase()).toSet(),
    );
    if (targets.isEmpty) {
      if (isBroadcastOrGroup) {
        return DeliverToLocalDecision(packet);
      }
      if (packet.type == MeshPacketType.voicePcm ||
          packet.type == MeshPacketType.videoFrame ||
          packet.type == MeshPacketType.typing ||
          packet.type == MeshPacketType.peerGpsSync ||
          packet.type == MeshPacketType.pingCheck) {
        return RelayBlockedDecision(
          'No next-hop route for ${packet.type.name} -> @$normReceiver',
          missingRouteTargetPeerId: normReceiver,
        );
      }
      _enqueueRelayBuffer(
        BufferedRelayPacket(
          packet: forwarded,
          receivedFromLinkId: fromLinkId,
          storedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      return RelayBlockedDecision(
        'Buffered for Store-and-Forward (discovering route to @$normReceiver)',
        storedForForward: true,
        missingRouteTargetPeerId: normReceiver,
      );
    }

    return ForwardPacketDecision(forwarded, targets);
  }

  HelloProcessedDecision _processHello(
    String fromLinkId,
    MeshPacket packet,
    String localUsername,
    int maxConfiguredHops,
  ) {
    var changed = false;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final normSender = packet.senderId.trim().toLowerCase();
    final prev = _directLinks[fromLinkId];
    if (prev == null ||
        prev.username != normSender ||
        prev.displayName != packet.senderName ||
        prev.avatarBase64 != packet.senderAvatarBase64 ||
        prev.ipAddress != packet.senderIp) {
      _directLinks[fromLinkId] = DirectLinkPeer(
        linkId: fromLinkId,
        username: normSender,
        displayName: packet.senderName,
        publicKeyBase64: packet.senderPublicKey,
        avatarBase64: packet.senderAvatarBase64,
        ipAddress: packet.senderIp,
      );
      changed = true;
    }

    final existingDirect = _routes[normSender];
    if (existingDirect == null ||
        !existingDirect.isDirect ||
        existingDirect.displayName != packet.senderName ||
        existingDirect.avatarBase64 != packet.senderAvatarBase64 ||
        existingDirect.ipAddress != packet.senderIp) {
      changed = true;
    }
    upsertDiscoveredRoute(
      MeshRouteEntry(
        peerId: normSender,
        displayName: packet.senderName,
        publicKeyBase64: packet.senderPublicKey,
        avatarBase64: packet.senderAvatarBase64,
        nextHopLinkId: fromLinkId,
        nextHopPeerId: normSender,
        hopCount: 1,
        isDirect: true,
        ipAddress: packet.senderIp,
        pathTrace: [packet.senderName],
        lastUpdatedMs: nowMs,
      ),
    );

    for (final adv in packet.routes) {
      final advPeer = adv.peerId.trim().toLowerCase();
      if (advPeer.isEmpty || advPeer == localUsername) continue;
      final candidateHops = adv.hopsAway + 1;
      if (candidateHops > maxConfiguredHops) continue;

      final current = _routes[advPeer];
      final trace = adv.pathTrace.isNotEmpty
          ? [packet.senderName, ...adv.pathTrace]
          : [packet.senderName];
      if (current == null ||
          (!current.isDirect && candidateHops <= current.hopCount) ||
          current.nextHopLinkId == fromLinkId) {
        changed = true;
      }
      upsertDiscoveredRoute(
        MeshRouteEntry(
          peerId: advPeer,
          displayName: adv.displayName,
          publicKeyBase64: adv.publicKeyBase64,
          avatarBase64: adv.avatarBase64,
          nextHopLinkId: fromLinkId,
          nextHopPeerId: normSender,
          viaNodeName: packet.senderName,
          hopCount: candidateHops,
          isDirect: false,
          ipAddress: adv.ipAddress,
          pathTrace: trace,
          lastUpdatedMs: nowMs,
        ),
      );
    }

    return HelloProcessedDecision(_routes.values.toList(), changed);
  }

  void clear() {
    _directLinks.clear();
    _routes.clear();
    _backupRoutes.clear();
    _lastRouteReqMs.clear();
    _seenTimestamps.clear();
    _seenRing.fillRange(0, _seenRing.length, null);
    _seenCursor = 0;
    _relayBuffer.clear();
  }
}
