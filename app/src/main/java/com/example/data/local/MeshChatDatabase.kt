package com.example.data.local

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase

@Database(
    entities = [LocalAccountEntity::class, PeerEntity::class, MessageEntity::class],
    version = 2,
    exportSchema = false
)
abstract class MeshChatDatabase : RoomDatabase() {
    abstract fun accountDao(): AccountDao
    abstract fun peerDao(): PeerDao
    abstract fun messageDao(): MessageDao

    companion object {
        @Volatile
        private var INSTANCE: MeshChatDatabase? = null

        fun getInstance(context: Context): MeshChatDatabase {
            return INSTANCE ?: synchronized(this) {
                INSTANCE ?: Room.databaseBuilder(
                    context.applicationContext,
                    MeshChatDatabase::class.java,
                    "meshchat_offline.db"
                )
                    .fallbackToDestructiveMigration(dropAllTables = true)
                    .build()
                    .also { INSTANCE = it }
            }
        }
    }
}
