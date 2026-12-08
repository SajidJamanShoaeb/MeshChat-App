package com.example.data.repository

import com.example.data.local.MessageDao
import com.example.data.local.MessageDeliveryStatus
import com.example.data.local.MessageEntity
import com.example.data.local.PeerDao
import com.example.data.local.PeerEntity
import com.example.data.local.PeerReachability
import kotlinx.coroutines.flow.Flow

class ChatRepository(
    private val peerDao: PeerDao,
    private val messageDao: MessageDao
) {
    fun observePeers(selfUsername: String): Flow<List<PeerEntity>> = peerDao.observePeers(selfUsername)

    fun observePeer(username: String): Flow<PeerEntity?> = peerDao.observePeer(username)

    fun observeMessages(ownerUsername: String, peerUsername: String): Flow<List<MessageEntity>> =
        messageDao.observeConversation(ownerUsername, peerUsername)

    suspend fun getPeer(username: String): PeerEntity? = peerDao.getPeer(username)

    suspend fun upsertDiscoveredPeer(
        username: String,
        displayName: String,
        publicKeyBase64: String,
        reachability: PeerReachability,
        hopCount: Int,
        viaPeerName: String?,
        deviceAddress: String? = null,
        ipAddress: String? = null
    ) {
        val existing = peerDao.getPeer(username)
        val updated = if (existing == null) {
            PeerEntity(
                username = username,
                displayName = displayName,
                publicKeyBase64 = publicKeyBase64,
                reachability = reachability.name,
                hopCount = hopCount,
                viaPeerName = viaPeerName,
                isFriend = false,
                deviceAddress = deviceAddress,
                ipAddress = ipAddress,
                lastSeen = System.currentTimeMillis()
            )
        } else {
            existing.copy(
                displayName = displayName.ifBlank { existing.displayName },
                publicKeyBase64 = publicKeyBase64.ifBlank { existing.publicKeyBase64 },
                reachability = reachability.name,
                hopCount = hopCount,
                viaPeerName = viaPeerName,
                deviceAddress = deviceAddress ?: existing.deviceAddress,
                ipAddress = ipAddress ?: existing.ipAddress,
                lastSeen = System.currentTimeMillis()
            )
        }
        peerDao.upsertPeer(updated)
    }

    suspend fun setFriend(username: String, isFriend: Boolean) = peerDao.setFriend(username, isFriend)

    suspend fun markAllPeersOffline() = peerDao.markAllOffline()

    suspend fun clearUnread(peerUsername: String) = peerDao.clearUnread(peerUsername)

    suspend fun saveOutgoingMessage(message: MessageEntity, previewText: String) {
        messageDao.insertMessage(message)
        peerDao.updateConversationSummary(
            username = message.conversationPeerId,
            preview = previewText,
            timestamp = message.timestamp,
            unreadDelta = 0
        )
    }

    suspend fun saveIncomingMessage(
        message: MessageEntity,
        previewText: String,
        senderDisplayName: String,
        senderPublicKey: String,
        isCurrentlyOpenChat: Boolean
    ): Boolean {
        val insertedRow = messageDao.insertMessage(message)
        if (insertedRow == -1L) return false

        if (peerDao.getPeer(message.senderId) == null) {
            peerDao.upsertPeer(
                PeerEntity(
                    username = message.senderId,
                    displayName = senderDisplayName,
                    publicKeyBase64 = senderPublicKey,
                    reachability = if (message.hopCount <= 1) PeerReachability.DIRECT.name else PeerReachability.MESH.name,
                    hopCount = message.hopCount,
                    isFriend = true,
                    lastSeen = System.currentTimeMillis()
                )
            )
        }
        peerDao.updateConversationSummary(
            username = message.senderId,
            preview = previewText,
            timestamp = message.timestamp,
            unreadDelta = if (isCurrentlyOpenChat) 0 else 1
        )
        return true
    }

    suspend fun updateMessageDelivery(
        messageId: String,
        status: MessageDeliveryStatus,
        hopCount: Int? = null,
        viaPath: String? = null
    ) {
        if (hopCount != null && viaPath != null) {
            messageDao.updateStatus(messageId, status.name, hopCount, viaPath)
        } else {
            messageDao.updateSimpleStatus(messageId, status.name)
        }
    }

    suspend fun getPendingOutgoingMessages(ownerUsername: String): List<MessageEntity> =
        messageDao.getPendingOutgoing(ownerUsername)
}
