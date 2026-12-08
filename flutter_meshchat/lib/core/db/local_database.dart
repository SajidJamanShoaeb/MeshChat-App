import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../models/mesh_models.dart';

class LocalDatabase {
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    } else {
      databaseFactory = sqflite.databaseFactory;
    }

    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'meshchat_local.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE local_accounts (
            username TEXT PRIMARY KEY,
            display_name TEXT NOT NULL,
            password_hash TEXT NOT NULL,
            password_salt TEXT NOT NULL,
            public_key TEXT NOT NULL,
            private_key TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE peers (
            owner_username TEXT NOT NULL,
            username TEXT NOT NULL,
            display_name TEXT NOT NULL,
            public_key TEXT NOT NULL DEFAULT '',
            is_friend INTEGER NOT NULL DEFAULT 0,
            reachability TEXT NOT NULL DEFAULT 'offline',
            hop_count INTEGER NOT NULL DEFAULT 0,
            via_peer_name TEXT,
            last_ip TEXT,
            device_address TEXT,
            last_message_preview TEXT NOT NULL DEFAULT '',
            last_seen_ms INTEGER NOT NULL,
            unread_count INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (owner_username, username)
          )
        ''');

        await db.execute('''
          CREATE TABLE messages (
            id TEXT PRIMARY KEY,
            owner_username TEXT NOT NULL,
            peer_username TEXT NOT NULL,
            sender_id TEXT NOT NULL,
            receiver_id TEXT NOT NULL,
            content TEXT NOT NULL,
            kind TEXT NOT NULL DEFAULT 'text',
            media_local_path TEXT,
            timestamp INTEGER NOT NULL,
            is_outgoing INTEGER NOT NULL,
            status TEXT NOT NULL,
            hop_count INTEGER NOT NULL DEFAULT 1,
            via_path TEXT NOT NULL DEFAULT ''
          )
        ''');

        await db.execute('''
          CREATE TABLE app_settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
      },
    );
    return _db!;
  }

  Future<LocalAccount?> getAccount(String username) async {
    final db = await database;
    final rows = await db.query(
      'local_accounts',
      where: 'username = ?',
      whereArgs: [username],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return LocalAccount.fromDb(rows.first);
  }

  Future<void> saveAccount(LocalAccount account) async {
    final db = await database;
    await db.insert(
      'local_accounts',
      account.toDb(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<List<PeerContact>> getPeers(String ownerUsername) async {
    final db = await database;
    final rows = await db.query(
      'peers',
      where: 'owner_username = ?',
      whereArgs: [ownerUsername],
      orderBy: 'is_friend DESC, last_seen_ms DESC',
    );
    return rows.map(PeerContact.fromDb).toList();
  }

  Future<PeerContact?> getPeer(String ownerUsername, String username) async {
    final db = await database;
    final rows = await db.query(
      'peers',
      where: 'owner_username = ? AND username = ?',
      whereArgs: [ownerUsername, username],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return PeerContact.fromDb(rows.first);
  }

  Future<void> upsertPeer(PeerContact peer) async {
    final db = await database;
    await db.insert(
      'peers',
      peer.toDb(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> markAllPeersOffline(String ownerUsername) async {
    final db = await database;
    await db.update(
      'peers',
      {'reachability': PeerReachability.offline.name, 'hop_count': 0, 'via_peer_name': null},
      where: 'owner_username = ?',
      whereArgs: [ownerUsername],
    );
  }

  Future<void> clearUnread(String ownerUsername, String peerUsername) async {
    final db = await database;
    await db.update(
      'peers',
      {'unread_count': 0},
      where: 'owner_username = ? AND username = ?',
      whereArgs: [ownerUsername, peerUsername],
    );
  }

  Future<List<ChatMessage>> getMessages(
    String ownerUsername,
    String peerUsername,
  ) async {
    final db = await database;
    final rows = await db.query(
      'messages',
      where: 'owner_username = ? AND peer_username = ?',
      whereArgs: [ownerUsername, peerUsername],
      orderBy: 'timestamp ASC',
    );
    return rows.map(ChatMessage.fromDb).toList();
  }

  Future<List<ChatMessage>> getPendingMessagesForPeer(
    String ownerUsername,
    String peerUsername,
  ) async {
    final db = await database;
    final rows = await db.query(
      'messages',
      where: 'owner_username = ? AND peer_username = ? AND is_outgoing = 1 AND status = ?',
      whereArgs: [ownerUsername, peerUsername, DeliveryStatus.pending.name],
      orderBy: 'timestamp ASC',
    );
    return rows.map(ChatMessage.fromDb).toList();
  }

  Future<void> insertMessage(ChatMessage msg) async {
    final db = await database;
    await db.insert(
      'messages',
      msg.toDb(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> updateMessageDelivery({
    required String messageId,
    required DeliveryStatus status,
    required int hopCount,
    required String viaPath,
  }) async {
    final db = await database;
    await db.update(
      'messages',
      {
        'status': status.name,
        'hop_count': hopCount,
        'via_path': viaPath,
      },
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }
}
