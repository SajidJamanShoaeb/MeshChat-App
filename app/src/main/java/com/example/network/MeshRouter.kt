package com.example.network

data class DirectLinkPeer(
    val linkId: String,
    val username: String,
    val displayName: String,
    val publicKeyBase64: String,
    val ipAddress: String? = null,
    val connectedAt: Long = System.currentTimeMillis()
)

data class MeshRouteEntry(
    val peerId: String,
    val displayName: String,
    val publicKeyBase64: String,
    val nextHopLinkId: String,
    val viaNodeName: String?,
    val hopCount: Int,
    val isDirect: Boolean,
    val ipAddress: String? = null,
    val updatedAt: Long = System.currentTimeMillis()
)

data class BufferedRelayPacket(
    val packet: MeshPacket,
    val receivedFromLinkId: String,
    val storedAtMs: Long
)

sealed interface MeshRoutingDecision {
    data object DuplicateDropped : MeshRoutingDecision
    data class HelloProcessed(
        val activeRoutes: List<MeshRouteEntry>,
        val topologyChanged: Boolean
    ) : MeshRoutingDecision
    data class DeliverToLocal(val packet: MeshPacket) : MeshRoutingDecision
    data class ForwardPacket(
        val forwardedPacket: MeshPacket,
        val targetLinkIds: List<String>
    ) : MeshRoutingDecision
    data class RelayBlocked(val reason: String, val storedForForward: Boolean = false) : MeshRoutingDecision
}

/**
 * Meshtastic-inspired Wi-Fi Mesh Router:
 * - Maintains bounded LRU cache of seen PacketIDs to stop broadcast storms.
 * - Decrements HopCount (TTL) on relay and stops forwarding when HopCount reaches 0.
 * - Supports Store-and-Forward buffering when temporarily disconnected from target/neighbors.
 */
class MeshRouter(
    private val maxSeenPackets: Int = 1500,
    private val maxRelayBuffer: Int = 50
) {
    private val lock = Any()
    private val directLinks = mutableMapOf<String, DirectLinkPeer>() // linkId -> DirectLinkPeer
    private val routes = mutableMapOf<String, MeshRouteEntry>()      // peerId -> MeshRouteEntry
    private val relayBuffer = ArrayDeque<BufferedRelayPacket>()
    private val seenPackets = object : LinkedHashMap<String, Long>(maxSeenPackets, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Long>?): Boolean {
            return size > maxSeenPackets
        }
    }

    fun registerDirectLink(
        linkId: String,
        username: String,
        displayName: String,
        publicKeyBase64: String,
        ipAddress: String?
    ): List<MeshRouteEntry> = synchronized(lock) {
        directLinks[linkId] = DirectLinkPeer(
            linkId = linkId,
            username = username,
            displayName = displayName,
            publicKeyBase64 = publicKeyBase64,
            ipAddress = ipAddress
        )
        routes[username] = MeshRouteEntry(
            peerId = username,
            displayName = displayName,
            publicKeyBase64 = publicKeyBase64,
            nextHopLinkId = linkId,
            viaNodeName = null,
            hopCount = 1,
            isDirect = true,
            ipAddress = ipAddress
        )
        routes.values.toList()
    }

    fun unregisterLink(linkId: String): Pair<DirectLinkPeer?, List<MeshRouteEntry>> = synchronized(lock) {
        val removed = directLinks.remove(linkId)
        val iterator = routes.entries.iterator()
        while (iterator.hasNext()) {
            val entry = iterator.next()
            if (entry.value.nextHopLinkId == linkId) {
                iterator.remove()
            }
        }
        directLinks.values.forEach { direct ->
            routes[direct.username] = MeshRouteEntry(
                peerId = direct.username,
                displayName = direct.displayName,
                publicKeyBase64 = direct.publicKeyBase64,
                nextHopLinkId = direct.linkId,
                viaNodeName = null,
                hopCount = 1,
                isDirect = true,
                ipAddress = direct.ipAddress
            )
        }
        removed to routes.values.toList()
    }

    fun getDirectLinks(): List<DirectLinkPeer> = synchronized(lock) { directLinks.values.toList() }

    fun getAllRoutes(): List<MeshRouteEntry> = synchronized(lock) { routes.values.toList() }

    fun getRoute(peerId: String): MeshRouteEntry? = synchronized(lock) { routes[peerId] }

    fun markPacketSeenLocally(packetId: String) = synchronized(lock) {
        seenPackets[packetId] = System.currentTimeMillis()
    }

    fun buildHelloPacket(
        localUsername: String,
        localDisplayName: String,
        localPublicKey: String,
        localIp: String?,
        hopLimit: Int
    ): MeshPacket = synchronized(lock) {
        val advertised = routes.values
            .filter { it.peerId != localUsername && it.hopCount < hopLimit }
            .map { route ->
                RouteAdvertisement(
                    peerId = route.peerId,
                    displayName = route.displayName,
                    publicKeyBase64 = route.publicKeyBase64,
                    hopsAway = route.hopCount,
                    viaNodeName = localDisplayName,
                    ipAddress = route.ipAddress
                )
            }
        MeshPacket(
            type = MeshPacketType.HELLO,
            senderId = localUsername,
            senderName = localDisplayName,
            senderPublicKey = localPublicKey,
            receiverId = MeshPacket.BROADCAST_TARGET,
            hopCount = 1,
            maxHops = 1,
            visitedNodes = listOf(localUsername),
            senderIp = localIp,
            routes = advertised
        )
    }

    fun resolveOutboundLinks(
        targetPeerId: String,
        excludeLinkId: String? = null,
        visitedNodes: Set<String> = emptySet()
    ): List<String> = synchronized(lock) {
        val knownRoute = routes[targetPeerId]
        if (knownRoute != null && knownRoute.nextHopLinkId != excludeLinkId) {
            val nextPeer = directLinks[knownRoute.nextHopLinkId]
            if (nextPeer != null && nextPeer.username !in visitedNodes) {
                return@synchronized listOf(knownRoute.nextHopLinkId)
            }
        }
        // Meshtastic-style controlled flood across all other active Wi-Fi links
        directLinks.values
            .filter { it.linkId != excludeLinkId && it.username !in visitedNodes }
            .map { it.linkId }
    }

    /**
     * Store-and-forward drain: returns buffered relay packets eligible for a newly connected peer.
     */
    fun drainStoreAndForwardForNewLink(newLinkId: String): List<MeshPacket> = synchronized(lock) {
        val now = System.currentTimeMillis()
        val peer = directLinks[newLinkId] ?: return@synchronized emptyList()
        val eligible = mutableListOf<MeshPacket>()
        val iterator = relayBuffer.iterator()
        while (iterator.hasNext()) {
            val buffered = iterator.next()
            if (now - buffered.storedAtMs > 5 * 60_000L) {
                iterator.remove()
                continue
            }
            if (buffered.receivedFromLinkId != newLinkId &&
                peer.username !in buffered.packet.visitedNodes
            ) {
                eligible += buffered.packet
            }
        }
        eligible
    }

    fun handleIncomingPacket(
        fromLinkId: String,
        packet: MeshPacket,
        localUsername: String,
        meshExtenderEnabled: Boolean,
        canRelayForBattery: Boolean,
        maxConfiguredHops: Int = 7
    ): MeshRoutingDecision = synchronized(lock) {
        if (packet.type == MeshPacketType.HELLO) {
            return@synchronized processHello(fromLinkId, packet, localUsername, maxConfiguredHops)
        }

        if (seenPackets.containsKey(packet.packetId)) {
            return@synchronized MeshRoutingDecision.DuplicateDropped
        }
        seenPackets[packet.packetId] = System.currentTimeMillis()

        // Addressed to this phone
        if (packet.receiverId == localUsername) {
            return@synchronized MeshRoutingDecision.DeliverToLocal(packet)
        }

        // Intermediate Meshtastic-style Repeater logic
        if (!meshExtenderEnabled) {
            return@synchronized MeshRoutingDecision.RelayBlocked(
                reason = "Mesh Signal Extender OFF (battery saving)"
            )
        }
        if (!canRelayForBattery) {
            return@synchronized MeshRoutingDecision.RelayBlocked(
                reason = "Battery protection threshold active"
            )
        }
        if (packet.hopCount <= 0) {
            return@synchronized MeshRoutingDecision.RelayBlocked(
                reason = "HopCount reached 0 (TTL expired)"
            )
        }
        if (packet.visitedNodes.contains(localUsername)) {
            return@synchronized MeshRoutingDecision.DuplicateDropped
        }

        val decrementedHopCount = packet.hopCount - 1
        if (decrementedHopCount <= 0) {
            return@synchronized MeshRoutingDecision.RelayBlocked(
                reason = "Final hop reached (HopCount=0 after decrement)"
            )
        }

        val updatedVisited = packet.visitedNodes + localUsername
        val forwarded = packet.copy(
            hopCount = decrementedHopCount,
            visitedNodes = updatedVisited
        )
        val targets = resolveOutboundLinks(
            targetPeerId = packet.receiverId,
            excludeLinkId = fromLinkId,
            visitedNodes = updatedVisited.toSet()
        )
        if (targets.isEmpty()) {
            enqueueStoreAndForward(forwarded, fromLinkId)
            return@synchronized MeshRoutingDecision.RelayBlocked(
                reason = "Buffered for Store-and-Forward until another Wi-Fi peer connects",
                storedForForward = true
            )
        }
        MeshRoutingDecision.ForwardPacket(forwardedPacket = forwarded, targetLinkIds = targets)
    }

    private fun enqueueStoreAndForward(packet: MeshPacket, fromLinkId: String) {
        if (relayBuffer.size >= maxRelayBuffer) {
            relayBuffer.removeFirst()
        }
        relayBuffer.addLast(
            BufferedRelayPacket(
                packet = packet,
                receivedFromLinkId = fromLinkId,
                storedAtMs = System.currentTimeMillis()
            )
        )
    }

    private fun processHello(
        fromLinkId: String,
        packet: MeshPacket,
        localUsername: String,
        maxConfiguredHops: Int
    ): MeshRoutingDecision.HelloProcessed {
        var changed = false
        val previous = directLinks[fromLinkId]
        if (previous == null ||
            previous.username != packet.senderId ||
            previous.displayName != packet.senderName ||
            previous.publicKeyBase64 != packet.senderPublicKey ||
            previous.ipAddress != packet.senderIp
        ) {
            directLinks[fromLinkId] = DirectLinkPeer(
                linkId = fromLinkId,
                username = packet.senderId,
                displayName = packet.senderName,
                publicKeyBase64 = packet.senderPublicKey,
                ipAddress = packet.senderIp
            )
            changed = true
        }

        val directRoute = MeshRouteEntry(
            peerId = packet.senderId,
            displayName = packet.senderName,
            publicKeyBase64 = packet.senderPublicKey,
            nextHopLinkId = fromLinkId,
            viaNodeName = null,
            hopCount = 1,
            isDirect = true,
            ipAddress = packet.senderIp
        )
        if (routes[packet.senderId] != directRoute) {
            routes[packet.senderId] = directRoute
            changed = true
        }

        packet.routes.forEach { adv ->
            if (adv.peerId == localUsername) return@forEach
            val candidateHops = adv.hopsAway + 1
            if (candidateHops > maxConfiguredHops) return@forEach

            val current = routes[adv.peerId]
            val shouldUpdate = current == null ||
                (!current.isDirect && candidateHops <= current.hopCount) ||
                (current.nextHopLinkId == fromLinkId)
            if (shouldUpdate) {
                val updated = MeshRouteEntry(
                    peerId = adv.peerId,
                    displayName = adv.displayName,
                    publicKeyBase64 = adv.publicKeyBase64,
                    nextHopLinkId = fromLinkId,
                    viaNodeName = packet.senderName,
                    hopCount = candidateHops,
                    isDirect = false,
                    ipAddress = adv.ipAddress
                )
                if (current != updated) {
                    routes[adv.peerId] = updated
                    changed = true
                }
            }
        }

        return MeshRoutingDecision.HelloProcessed(
            activeRoutes = routes.values.toList(),
            topologyChanged = changed
        )
    }

    fun clear() = synchronized(lock) {
        directLinks.clear()
        routes.clear()
        seenPackets.clear()
        relayBuffer.clear()
    }
}
