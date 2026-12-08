package com.example.data.local

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import kotlinx.coroutines.flow.Flow

@Dao
interface AccountDao {
    @Insert(onConflict = OnConflictStrategy.ABORT)
    suspend fun insertAccount(account: LocalAccountEntity)

    @Query("SELECT * FROM local_accounts WHERE username = :username LIMIT 1")
    suspend fun getAccount(username: String): LocalAccountEntity?

    @Query("SELECT * FROM local_accounts WHERE username = :username LIMIT 1")
    fun observeAccount(username: String): Flow<LocalAccountEntity?>

    @Query("UPDATE local_accounts SET displayName = :displayName WHERE username = :username")
    suspend fun updateDisplayName(username: String, displayName: String)

    @Query("SELECT COUNT(*) FROM local_accounts")
    suspend fun getAccountCount(): Int
}

@Dao
interface PeerDao {
    @Query(
        """
        SELECT * FROM peers
        WHERE username != :selfUsername
          AND (isFriend = 1 OR reachability != 'OFFLINE')
        ORDER BY
            CASE reachability
                WHEN 'DIRECT' THEN 0
                WHEN 'MESH' THEN 1
                ELSE 2
            END ASC,
            isFriend DESC,
            lastMessageTime DESC,
            lastSeen DESC
        """
    )
    fun observePeers(selfUsername: String): Flow<List<PeerEntity>>

    @Query("SELECT * FROM peers WHERE username = :username LIMIT 1")
    fun observePeer(username: String): Flow<PeerEntity?>

    @Query("SELECT * FROM peers WHERE username = :username LIMIT 1")
    suspend fun getPeer(username: String): PeerEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertPeer(peer: PeerEntity)

    @Query("UPDATE peers SET isFriend = :isFriend WHERE username = :username")
    suspend fun setFriend(username: String, isFriend: Boolean)

    @Query("UPDATE peers SET reachability = 'OFFLINE', hopCount = 0, viaPeerName = NULL, ipAddress = NULL")
    suspend fun markAllOffline()

    @Query(
        """
        UPDATE peers
        SET lastMessagePreview = :preview,
            lastMessageTime = :timestamp,
            unreadCount = unreadCount + :unreadDelta,
            isFriend = 1
        WHERE username = :username
        """
    )
    suspend fun updateConversationSummary(
        username: String,
        preview: String,
        timestamp: Long,
        unreadDelta: Int
    )

    @Query("UPDATE peers SET unreadCount = 0 WHERE username = :username")
    suspend fun clearUnread(username: String)
}

@Dao
interface MessageDao {
    @Query(
        """
        SELECT * FROM messages
        WHERE ownerUsername = :ownerUsername AND conversationPeerId = :peerUsername
        ORDER BY timestamp ASC
        """
    )
    fun observeConversation(ownerUsername: String, peerUsername: String): Flow<List<MessageEntity>>

    @Query(
        """
        SELECT * FROM messages
        WHERE ownerUsername = :ownerUsername AND status = 'PENDING' AND isOutgoing = 1
        ORDER BY timestamp ASC
        """
    )
    suspend fun getPendingOutgoing(ownerUsername: String): List<MessageEntity>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertMessage(message: MessageEntity): Long

    @Query("UPDATE messages SET status = :status, hopCount = :hopCount, viaPath = :viaPath WHERE id = :messageId")
    suspend fun updateStatus(messageId: String, status: String, hopCount: Int, viaPath: String)

    @Query("UPDATE messages SET status = :status WHERE id = :messageId")
    suspend fun updateSimpleStatus(messageId: String, status: String)
}
