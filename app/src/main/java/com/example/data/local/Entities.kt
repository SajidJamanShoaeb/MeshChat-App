package com.example.data.local

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

enum class PeerReachability {
    DIRECT,
    MESH,
    OFFLINE
}

enum class MessageDeliveryStatus {
    PENDING,
    SENT,
    RELAYED,
    DELIVERED
}

enum class ChatMessageKind {
    TEXT,
    IMAGE,
    CALL_LOG
}

@Entity(tableName = "local_accounts")
data class LocalAccountEntity(
    @PrimaryKey
    val username: String,
    val displayName: String,
    val passwordHash: String,
    val passwordSalt: String,
    val publicKeyBase64: String,
    val createdAt: Long = System.currentTimeMillis()
)

@Entity(tableName = "peers")
data class PeerEntity(
    @PrimaryKey
    val username: String,
    val displayName: String,
    val publicKeyBase64: String,
    val reachability: String = PeerReachability.OFFLINE.name,
    val hopCount: Int = 0,
    val viaPeerName: String? = null,
    val isFriend: Boolean = false,
    val deviceAddress: String? = null,
    val ipAddress: String? = null,
    val lastSeen: Long = System.currentTimeMillis(),
    val unreadCount: Int = 0,
    val lastMessagePreview: String = "",
    val lastMessageTime: Long = 0L
) {
    fun reachabilityEnum(): PeerReachability =
        runCatching { PeerReachability.valueOf(reachability) }.getOrDefault(PeerReachability.OFFLINE)

    fun isReachableOnline(): Boolean {
        val state = reachabilityEnum()
        return state == PeerReachability.DIRECT || state == PeerReachability.MESH
    }
}

@Entity(
    tableName = "messages",
    indices = [
        Index(value = ["ownerUsername", "conversationPeerId", "timestamp"]),
        Index(value = ["ownerUsername", "status"])
    ]
)
data class MessageEntity(
    @PrimaryKey
    val id: String,
    val ownerUsername: String,
    val conversationPeerId: String,
    val senderId: String,
    val receiverId: String,
    val content: String,
    val messageType: String = ChatMessageKind.TEXT.name,
    val mediaLocalPath: String? = null,
    val timestamp: Long,
    val isOutgoing: Boolean,
    val status: String = MessageDeliveryStatus.PENDING.name,
    val hopCount: Int = 1,
    val viaPath: String = ""
) {
    fun statusEnum(): MessageDeliveryStatus =
        runCatching { MessageDeliveryStatus.valueOf(status) }.getOrDefault(MessageDeliveryStatus.PENDING)

    fun kindEnum(): ChatMessageKind =
        runCatching { ChatMessageKind.valueOf(messageType) }.getOrDefault(ChatMessageKind.TEXT)
}
