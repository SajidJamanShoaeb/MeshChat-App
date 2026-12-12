import 'dart:collection';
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

sealed class MeshRoutingDecision {}

class DuplicateDroppedDecision extends MeshRoutingDecision {}

class HelloProcessedDecision extends MeshRoutingDecision {
  final List<MeshRouteEntry> activeRoutes;
  final bool topologyChanged;
  HelloProcessedDecision(this.activeRoutes, this.topologyChanged);
}

class DeliverToLocalDecision extends MeshRoutingDecision {
  final MeshPacket packet;
  DeliverToLocalDecision(this.packet);
}

class ForwardPacketDecision extends MeshRoutingDecision {
  final MeshPacket forwardedPacket;
  final List<String> targetLinkIds;
  ForwardPacketDecision(this.forwardedPacket, this.targetLinkIds);
}

class RelayBlockedDecision extends MeshRoutingDecision {
  final String reason;
  final bool storedForForward;
  RelayBlockedDecision(this.reason, {this.storedForForward = false});
}

/// Meshtastic-inspired decentralized Wi-Fi Mesh Router:
/// - Bounded LRU cache of seen PacketIDs (prevents broadcast storms).
/// - HopCount TTL decrement per relay hop.
/// - Store-and-Forward buffer for disconnected/intermittent links.
class MeshRouter {
  final int maxSeenPackets;
  final int maxRelayBuffer;

  final Map<String, DirectLinkPeer> _directLinks = {};
  final Map<String, MeshRouteEntry> _routes = {};
  final ListQueue<BufferedRelayPacket> _relayBuffer = ListQueue();
  final LinkedHashMap<String, int> _seenPackets = LinkedHashMap();

  MeshRouter({this.maxSeenPackets = 1500, this.maxRelayBuffer = 50});

  List<DirectLinkPeer> get directLinks => _directLinks.values.toList();
  List<MeshRouteEntry> get allRoutes => _routes.values.toList();
  MeshRouteEntry? getRoute(String peerId) => _routes[peerId];

  void markPacketSeenLocally(String packetId) {
    _recordSeen(packetId);
  }

  void _recordSeen(String packetId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _seenPackets.removeWhere((_, ts) => now - ts > 60000);
    _seenPackets.remove(packetId);
    _seenPackets[packetId] = now;
    while (_seenPackets.length > maxSeenPackets) {
      _seenPackets.remove(_seenPackets.keys.first);
    }
  }

  bool hasSeenRecently(String packetId) {
    final ts = _seenPackets[packetId];
    if (ts == null) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - ts > 60000) {
      _seenPackets.remove(packetId);
      return false;
    }
    return true;
  }

  List<MeshRouteEntry> unregisterLink(String linkId) {
    _directLinks.remove(linkId);
    _routes.removeWhere((_, entry) => entry.nextHopLinkId == linkId);
    for (final direct in _directLinks.values) {
      _routes[direct.username] = MeshRouteEntry(
        peerId: direct.username,
        displayName: direct.displayName,
        publicKeyBase64: direct.publicKeyBase64,
        avatarBase64: direct.avatarBase64,
        nextHopLinkId: direct.linkId,
        hopCount: 1,
        isDirect: true,
        ipAddress: direct.ipAddress,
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
      _routes.removeWhere((_, entry) => entry.nextHopLinkId == linkId);
    }
    _routes.remove(norm);
    for (final direct in _directLinks.values) {
      _routes[direct.username] = MeshRouteEntry(
        peerId: direct.username,
        displayName: direct.displayName,
        publicKeyBase64: direct.publicKeyBase64,
        avatarBase64: direct.avatarBase64,
        nextHopLinkId: direct.linkId,
        hopCount: 1,
        isDirect: true,
        ipAddress: direct.ipAddress,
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
  }) {
    final advertised = _routes.values
        .where((r) => r.peerId != localUsername && r.hopCount < hopLimit)
        .map(
          (r) => RouteAdvertisement(
            peerId: r.peerId,
            displayName: r.displayName,
            publicKeyBase64: r.publicKeyBase64,
            avatarBase64: r.avatarBase64,
            hopsAway: r.hopCount,
            viaNodeName: localDisplayName,
            ipAddress: r.ipAddress,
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
      senderIp: localIp,
      routes: advertised,
    );
  }

  List<String> resolveOutboundLinks({
    required String targetPeerId,
    String? excludeLinkId,
    Set<String> visitedNodes = const {},
  }) {
    final knownRoute = _routes[targetPeerId];
    if (knownRoute != null && knownRoute.nextHopLinkId != excludeLinkId) {
      final nextPeer = _directLinks[knownRoute.nextHopLinkId];
      if (nextPeer != null && !visitedNodes.contains(nextPeer.username)) {
        return [knownRoute.nextHopLinkId];
      }
    }
    return _directLinks.values
        .where((p) => p.linkId != excludeLinkId && !visitedNodes.contains(p.username))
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
      if (buffered.receivedFromLinkId != newLinkId &&
          !buffered.packet.visitedNodes.contains(peer.username)) {
        eligible.add(buffered.packet);
      }
      retained.add(buffered);
    }
    _relayBuffer
      ..clear()
      ..addAll(retained);
    return eligible;
  }

  MeshRoutingDecision handleIncomingPacket({
    required String fromLinkId,
    required MeshPacket packet,
    required String localUsername,
    required bool meshExtenderEnabled,
    required bool canRelayForBattery,
    int maxConfiguredHops = 7,
  }) {
    if (packet.type == MeshPacketType.hello) {
      return _processHello(fromLinkId, packet, localUsername, maxConfiguredHops);
    }

    if (packet.type != MeshPacketType.voicePcm &&
        packet.type != MeshPacketType.videoFrame &&
        packet.type != MeshPacketType.typing) {
      if (hasSeenRecently(packet.packetId)) {
        return DuplicateDroppedDecision();
      }
      _recordSeen(packet.packetId);
    }

    final isBroadcastOrGroup = packet.receiverId == MeshPacket.broadcastTarget ||
        packet.receiverId == 'ALL' ||
        packet.type == MeshPacketType.presence ||
        packet.type == MeshPacketType.groupCreate ||
        packet.type == MeshPacketType.groupMsg ||
        packet.type == MeshPacketType.storyPost ||
        packet.type == MeshPacketType.storyView ||
        packet.type == MeshPacketType.peerGpsSync ||
        packet.type == MeshPacketType.sosAlert ||
        packet.type == MeshPacketType.sosStop;

    if (packet.receiverId == localUsername) {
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
    final effectiveMax =
        packet.maxHops < maxConfiguredHops ? packet.maxHops : maxConfiguredHops;
    if (packet.hopCount >= effectiveMax) {
      return isBroadcastOrGroup
          ? DeliverToLocalDecision(packet)
          : RelayBlockedDecision('HopCount TTL expired');
    }
    if (packet.visitedNodes.contains(localUsername)) {
      return DuplicateDroppedDecision();
    }

    final nextHop = packet.hopCount + 1;
    if (nextHop >= effectiveMax && !isBroadcastOrGroup) {
      // Still allow forwarding when nextHop <= effectiveMax! Wait: if origin hopCount=0,
      // neighbor nextHop=1, 2nd relay=2 ... up to effectiveMax (5).
    }

    final updatedVisited = [...packet.visitedNodes, localUsername];
    final forwarded = packet.copyWith(
      hopCount: nextHop,
      visitedNodes: updatedVisited,
    );
    final targets = resolveOutboundLinks(
      targetPeerId: isBroadcastOrGroup
          ? MeshPacket.broadcastTarget
          : packet.receiverId,
      excludeLinkId: fromLinkId,
      visitedNodes: updatedVisited.toSet(),
    );
    if (targets.isEmpty) {
      if (isBroadcastOrGroup) {
        return DeliverToLocalDecision(packet);
      }
      if (packet.type == MeshPacketType.voicePcm ||
          packet.type == MeshPacketType.videoFrame ||
          packet.type == MeshPacketType.typing ||
          packet.type == MeshPacketType.peerGpsSync) {
        return RelayBlockedDecision('No relay target for ephemeral media');
      }
      if (_relayBuffer.length >= maxRelayBuffer) {
        _relayBuffer.removeFirst();
      }
      _relayBuffer.addLast(
        BufferedRelayPacket(
          packet: forwarded,
          receivedFromLinkId: fromLinkId,
          storedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      return RelayBlockedDecision(
        'Buffered for Store-and-Forward',
        storedForForward: true,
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
    final prev = _directLinks[fromLinkId];
    if (prev == null ||
        prev.username != packet.senderId ||
        prev.displayName != packet.senderName ||
        prev.avatarBase64 != packet.senderAvatarBase64 ||
        prev.ipAddress != packet.senderIp) {
      _directLinks[fromLinkId] = DirectLinkPeer(
        linkId: fromLinkId,
        username: packet.senderId,
        displayName: packet.senderName,
        publicKeyBase64: packet.senderPublicKey,
        avatarBase64: packet.senderAvatarBase64,
        ipAddress: packet.senderIp,
      );
      changed = true;
    }

    final existingDirect = _routes[packet.senderId];
    if (existingDirect == null ||
        !existingDirect.isDirect ||
        existingDirect.displayName != packet.senderName ||
        existingDirect.avatarBase64 != packet.senderAvatarBase64 ||
        existingDirect.ipAddress != packet.senderIp) {
      _routes[packet.senderId] = MeshRouteEntry(
        peerId: packet.senderId,
        displayName: packet.senderName,
        publicKeyBase64: packet.senderPublicKey,
        avatarBase64: packet.senderAvatarBase64,
        nextHopLinkId: fromLinkId,
        hopCount: 1,
        isDirect: true,
        ipAddress: packet.senderIp,
      );
      changed = true;
    }

    for (final adv in packet.routes) {
      if (adv.peerId == localUsername) continue;
      final candidateHops = adv.hopsAway + 1;
      if (candidateHops > maxConfiguredHops) continue;

      final current = _routes[adv.peerId];
      final shouldUpdate = current == null ||
          (!current.isDirect && candidateHops <= current.hopCount) ||
          current.nextHopLinkId == fromLinkId;
      if (shouldUpdate) {
        _routes[adv.peerId] = MeshRouteEntry(
          peerId: adv.peerId,
          displayName: adv.displayName,
          publicKeyBase64: adv.publicKeyBase64,
          avatarBase64: adv.avatarBase64,
          nextHopLinkId: fromLinkId,
          viaNodeName: packet.senderName,
          hopCount: candidateHops,
          isDirect: false,
          ipAddress: adv.ipAddress,
        );
        changed = true;
      }
    }

    return HelloProcessedDecision(_routes.values.toList(), changed);
  }

  void clear() {
    _directLinks.clear();
    _routes.clear();
    _seenPackets.clear();
    _relayBuffer.clear();
  }
}
