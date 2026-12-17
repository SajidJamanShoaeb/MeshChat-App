package com.meshchat.app

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.File

data class BgPeerMeta(
    val displayName: String,
    val isFriend: Boolean,
    val isMuted: Boolean,
    val isBlocked: Boolean,
)

class MeshBgPacketStore private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, DB_NAME, null, DB_VERSION) {

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_PACKETS (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                sender_id TEXT NOT NULL,
                sender_name TEXT NOT NULL,
                conversation_key TEXT NOT NULL,
                packet_format TEXT NOT NULL,
                raw_payload TEXT NOT NULL,
                sender_ip TEXT NOT NULL DEFAULT '',
                sender_port INTEGER NOT NULL DEFAULT 0,
                received_at_ms INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS idx_bg_packets_ts ON $TABLE_PACKETS(received_at_ms ASC)"
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        onCreate(db)
    }

    companion object {
        private const val DB_NAME = "meshchat_bg_packets.db"
        private const val DB_VERSION = 1
        private const val TABLE_PACKETS = "pending_bg_packets"
        private const val MAX_ROWS = 300
        private const val RETENTION_MS = 14L * 24L * 60L * 60L * 1000L

        @Volatile
        private var instance: MeshBgPacketStore? = null

        private fun getInstance(context: Context): MeshBgPacketStore {
            return instance ?: synchronized(this) {
                instance ?: MeshBgPacketStore(context.applicationContext).also {
                    instance = it
                }
            }
        }

        @Synchronized
        fun savePacket(
            context: Context,
            id: String,
            kind: String,
            senderId: String,
            senderName: String,
            conversationKey: String,
            packetFormat: String,
            rawPayload: String,
            senderIp: String,
            senderPort: Int,
            receivedAtMs: Long,
        ) {
            if (id.isBlank() || rawPayload.isBlank() || kind == "call") return
            runCatching {
                val db = getInstance(context).writableDatabase
                val values = ContentValues().apply {
                    put("id", id)
                    put("kind", kind)
                    put("sender_id", senderId.trim().lowercase())
                    put("sender_name", senderName.ifBlank { senderId })
                    put("conversation_key", conversationKey)
                    put("packet_format", packetFormat)
                    put("raw_payload", rawPayload)
                    put("sender_ip", senderIp)
                    put("sender_port", senderPort)
                    put("received_at_ms", receivedAtMs)
                }
                db.insertWithOnConflict(
                    TABLE_PACKETS,
                    null,
                    values,
                    SQLiteDatabase.CONFLICT_IGNORE
                )

                val cutoff = System.currentTimeMillis() - RETENTION_MS
                db.delete(TABLE_PACKETS, "received_at_ms < ?", arrayOf(cutoff.toString()))
                db.execSQL(
                    """
                    DELETE FROM $TABLE_PACKETS
                    WHERE id NOT IN (
                        SELECT id FROM $TABLE_PACKETS
                        ORDER BY received_at_ms DESC
                        LIMIT ?
                    )
                    """.trimIndent(),
                    arrayOf(MAX_ROWS.toString())
                )
            }
        }

        @Synchronized
        fun hasPacket(context: Context, id: String): Boolean {
            if (id.isBlank()) return false
            return runCatching {
                val db = getInstance(context).readableDatabase
                db.rawQuery(
                    "SELECT 1 FROM $TABLE_PACKETS WHERE id = ? LIMIT 1",
                    arrayOf(id)
                ).use { c -> c.moveToFirst() }
            }.getOrDefault(false)
        }

        @Synchronized
        fun consumeAllPackets(context: Context): List<Map<String, Any>> {
            val out = mutableListOf<Map<String, Any>>()
            runCatching {
                val db = getInstance(context).writableDatabase
                db.beginTransaction()
                try {
                    // Never replay persisted call invites from offline storage.
                    db.delete(TABLE_PACKETS, "kind = ?", arrayOf("call"))
                    db.query(
                        TABLE_PACKETS,
                        arrayOf(
                            "id",
                            "kind",
                            "sender_id",
                            "sender_name",
                            "conversation_key",
                            "packet_format",
                            "raw_payload",
                            "sender_ip",
                            "sender_port",
                            "received_at_ms"
                        ),
                        null,
                        null,
                        null,
                        null,
                        "received_at_ms ASC"
                    ).use { cursor ->
                        while (cursor.moveToNext()) {
                            val rowKind = cursor.getString(1).orEmpty()
                            if (rowKind == "call") continue
                            out.add(
                                mapOf(
                                    "id" to cursor.getString(0).orEmpty(),
                                    "kind" to rowKind,
                                    "senderId" to cursor.getString(2).orEmpty(),
                                    "senderName" to cursor.getString(3).orEmpty(),
                                    "conversationKey" to cursor.getString(4).orEmpty(),
                                    "packetFormat" to cursor.getString(5).orEmpty(),
                                    "rawPayload" to cursor.getString(6).orEmpty(),
                                    "senderIp" to cursor.getString(7).orEmpty(),
                                    "senderPort" to cursor.getInt(8),
                                    "receivedAtMs" to cursor.getLong(9),
                                )
                            )
                        }
                    }
                    if (out.isNotEmpty()) {
                        db.delete(TABLE_PACKETS, null, null)
                    }
                    db.setTransactionSuccessful()
                } finally {
                    db.endTransaction()
                }
            }
            return out
        }

        fun readActiveUsername(context: Context): String {
            runCatching {
                val prefs = context.getSharedPreferences(
                    "FlutterSharedPreferences",
                    Context.MODE_PRIVATE
                )
                val saved = prefs.getString("flutter.saved_username", null)?.trim()?.lowercase()
                if (!saved.isNullOrEmpty()) return saved
            }
            return openLocalFlutterDbReadOnly(context)?.use { db ->
                runCatching {
                    db.rawQuery(
                        "SELECT value FROM app_settings WHERE key = ? LIMIT 1",
                        arrayOf("active_username")
                    ).use { c ->
                        if (c.moveToFirst()) c.getString(0)?.trim()?.lowercase().orEmpty() else ""
                    }
                }.getOrDefault("")
            }.orEmpty()
        }

        fun readPeerMeta(
            context: Context,
            ownerUsername: String,
            senderUsername: String,
        ): BgPeerMeta? {
            val cleanSender = senderUsername.trim().lowercase()
            val cleanOwner = ownerUsername.trim().lowercase()
            if (cleanSender.isEmpty() || cleanOwner.isEmpty()) return null
            return openLocalFlutterDbReadOnly(context)?.use { db ->
                runCatching {
                    var blocked = false
                    db.rawQuery(
                        "SELECT 1 FROM blocked_peers WHERE LOWER(owner_username) = ? AND LOWER(blocked_username) = ? LIMIT 1",
                        arrayOf(cleanOwner, cleanSender)
                    ).use { c ->
                        blocked = c.moveToFirst()
                    }
                    db.rawQuery(
                        "SELECT display_name, is_friend, is_muted, is_blocked FROM peers WHERE LOWER(owner_username) = ? AND LOWER(username) = ? LIMIT 1",
                        arrayOf(cleanOwner, cleanSender)
                    ).use { c ->
                        if (c.moveToFirst()) {
                            val name = c.getString(0)?.takeIf { it.isNotBlank() } ?: senderUsername
                            val friend = c.getInt(1) == 1
                            val muted = c.getInt(2) == 1
                            val peerBlocked = c.getInt(3) == 1
                            BgPeerMeta(
                                displayName = name,
                                isFriend = friend,
                                isMuted = muted,
                                isBlocked = blocked || peerBlocked,
                            )
                        } else if (blocked) {
                            BgPeerMeta(
                                displayName = senderUsername,
                                isFriend = false,
                                isMuted = false,
                                isBlocked = true,
                            )
                        } else {
                            null
                        }
                    }
                }.getOrNull()
            }
        }

        fun isMessageAlreadyInMainDb(context: Context, messageId: String): Boolean {
            if (messageId.isBlank()) return false
            return openLocalFlutterDbReadOnly(context)?.use { db ->
                runCatching {
                    db.rawQuery(
                        "SELECT 1 FROM messages WHERE id = ? LIMIT 1",
                        arrayOf(messageId)
                    ).use { c -> c.moveToFirst() }
                }.getOrDefault(false)
            } ?: false
        }

        private fun openLocalFlutterDbReadOnly(context: Context): SQLiteDatabase? {
            val dataDir = context.filesDir?.parentFile ?: return null
            val dbFile = File(File(dataDir, "app_flutter"), "meshchat_local.db")
            if (!dbFile.exists()) return null
            return runCatching {
                SQLiteDatabase.openDatabase(
                    dbFile.absolutePath,
                    null,
                    SQLiteDatabase.OPEN_READONLY or SQLiteDatabase.NO_LOCALIZED_COLLATORS
                )
            }.getOrNull()
        }
    }
}
