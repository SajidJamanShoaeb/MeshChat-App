package com.example.network

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.util.UUID

@Serializable
enum class MeshPacketType {
    HELLO,
    TEXT,
    IMAGE,
    ACK,
    CALL_OFFER,
    CALL_ACCEPT,
    CALL_DECLINE,
    CALL_END
}

@Serializable
data class RouteAdvertisement(
    val peerId: String,
    val displayName: String,
    val publicKeyBase64: String,
    val hopsAway: Int,
    val viaNodeName: String,
    val ipAddress: String? = null
)

/**
 * Meshtastic-inspired decentralized mesh packet:
 * - packetId (UUID) for deduplication against broadcast storms
 * - senderId / receiverId for logical addressing
 * - hopCount (TTL, 1..7) decremented on each relay hop
 * - encryptedPayload + iv (ECDH P-256 + AES-256-GCM)
 */
@Serializable
data class MeshPacket(
    val packetId: String = UUID.randomUUID().toString(),
    val type: MeshPacketType,
    val senderId: String,
    val senderName: String,
    val senderPublicKey: String,
    val receiverId: String,
    val hopCount: Int = DEFAULT_HOP_LIMIT,
    val maxHops: Int = DEFAULT_HOP_LIMIT,
    val visitedNodes: List<String> = emptyList(),
    val encryptedPayload: String = "",
    val iv: String = "",
    val ackForPacketId: String = "",
    val senderIp: String? = null,
    val voiceUdpPort: Int = 0,
    val routes: List<RouteAdvertisement> = emptyList(),
    val timestamp: Long = System.currentTimeMillis()
) {
    fun hopsTraversed(): Int = (maxHops - hopCount + 1).coerceAtLeast(1)

    fun toJsonBytes(): ByteArray = meshJson.encodeToString(this).toByteArray(Charsets.UTF_8)

    companion object {
        const val DEFAULT_HOP_LIMIT = 5
        const val BROADCAST_TARGET = "*"
        const val MAX_FRAME_BYTES = 1_500_000 // Guard against oversized malformed socket frames

        private val meshJson = Json {
            ignoreUnknownKeys = true
            encodeDefaults = true
        }

        fun fromJsonBytes(bytes: ByteArray): MeshPacket? {
            return runCatching {
                meshJson.decodeFromString<MeshPacket>(String(bytes, Charsets.UTF_8))
            }.getOrNull()
        }
    }
}
