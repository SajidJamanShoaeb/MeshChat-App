import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../models/mesh_models.dart';

class LocalDatabase {
  static const Duration _ioTimeout = Duration(seconds: 3);

  Database? _db;
  bool _sqliteUnavailable = false;
  SharedPreferences? _prefs;

  // Final memory-cache shield so UI flows never hang even if disk backends fail.
  final Map<String, LocalAccount> _memAccounts = {};
  final Map<String, String> _memSettings = {};
  final Map<String, PeerContact> _memPeers = {};
  final List<ChatMessage> _memMessages = [];

  Future<SharedPreferences?> _getPrefs() async {
    if (_prefs != null) return _prefs;
    try {
      _prefs = await SharedPreferences.getInstance().timeout(_ioTimeout);
      return _prefs;
    } catch (_) {
      return null;
    }
  }

  Future<Database?> _getSqliteDb() async {
    if (_sqliteUnavailable) return null;
    if (_db != null) return _db;

    try {
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
      } else {
        databaseFactory = sqflite.databaseFactory;
      }

      final dir = await getApplicationDocumentsDirectory().timeout(_ioTimeout);
      final dbPath = p.join(dir.path, 'meshchat_local.db');
      _db = await openDatabase(
        dbPath,
        version: 2,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE local_accounts (
              username TEXT PRIMARY KEY,
              display_name TEXT NOT NULL,
              password_hash TEXT NOT NULL,
              password_salt TEXT NOT NULL,
              public_key TEXT NOT NULL,
              private_key TEXT NOT NULL,
              avatar_base64 TEXT NOT NULL DEFAULT '',
              created_at INTEGER NOT NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE peers (
              owner_username TEXT NOT NULL,
              username TEXT NOT NULL,
              display_name TEXT NOT NULL,
              public_key TEXT NOT NULL DEFAULT '',
              avatar_base64 TEXT NOT NULL DEFAULT '',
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
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            try {
              await db.execute(
                "ALTER TABLE local_accounts ADD COLUMN avatar_base64 TEXT NOT NULL DEFAULT ''",
              );
            } catch (_) {}
            try {
              await db.execute(
                "ALTER TABLE peers ADD COLUMN avatar_base64 TEXT NOT NULL DEFAULT ''",
              );
            } catch (_) {}
          }
        },
      ).timeout(_ioTimeout);
      return _db;
    } catch (_) {
      _sqliteUnavailable = true;
      return null;
    }
  }

  Future<LocalAccount?> getAccount(String username) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'local_accounts',
              where: 'username = ?',
              whereArgs: [username],
              limit: 1,
            )
            .timeout(_ioTimeout);
        if (rows.isEmpty) return null;
        return LocalAccount.fromDb(rows.first);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      try {
        final raw = prefs.getString('acc_$username');
        if (raw != null) {
          return LocalAccount.fromDb(jsonDecode(raw) as Map<String, dynamic>);
        }
      } catch (_) {}
    }
    return _memAccounts[username];
  }

  Future<void> saveAccount(LocalAccount account) async {
    _memAccounts[account.username] = account;
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'local_accounts',
              account.toDb(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      try {
        await prefs
            .setString('acc_${account.username}', jsonEncode(account.toDb()))
            .timeout(_ioTimeout);
      } catch (_) {}
    }
  }

  Future<void> setSetting(String key, String value) async {
    _memSettings[key] = value;
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'app_settings',
              {'key': key, 'value': value},
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      try {
        await prefs.setString('cfg_$key', value).timeout(_ioTimeout);
      } catch (_) {}
    }
  }

  Future<String?> getSetting(String key) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'app_settings',
              where: 'key = ?',
              whereArgs: [key],
              limit: 1,
            )
            .timeout(_ioTimeout);
        if (rows.isEmpty) return null;
        return rows.first['value'] as String?;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      try {
        final v = prefs.getString('cfg_$key');
        if (v != null) return v;
      } catch (_) {}
    }
    return _memSettings[key];
  }

  Future<List<PeerContact>> getPeers(String ownerUsername) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'peers',
              where: 'owner_username = ?',
              whereArgs: [ownerUsername],
              orderBy: 'is_friend DESC, last_seen_ms DESC',
            )
            .timeout(_ioTimeout);
        return rows.map(PeerContact.fromDb).toList();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      try {
        final raw = prefs.getString('peers_$ownerUsername');
        if (raw != null) {
          final list = jsonDecode(raw) as List<dynamic>;
          return list
              .whereType<Map<String, dynamic>>()
              .map(PeerContact.fromDb)
              .toList();
        }
      } catch (_) {}
    }
    return _memPeers.values
        .where((p) => p.ownerUsername == ownerUsername)
        .toList();
  }

  Future<PeerContact?> getPeer(String ownerUsername, String username) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'peers',
              where: 'owner_username = ? AND username = ?',
              whereArgs: [ownerUsername, username],
              limit: 1,
            )
            .timeout(_ioTimeout);
        if (rows.isEmpty) return null;
        return PeerContact.fromDb(rows.first);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final all = await getPeers(ownerUsername);
    for (final peer in all) {
      if (peer.username == username) return peer;
    }
    return _memPeers['$ownerUsername:$username'];
  }

  Future<void> upsertPeer(PeerContact peer) async {
    _memPeers['${peer.ownerUsername}:${peer.username}'] = peer;
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'peers',
              peer.toDb(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final existing = await getPeers(peer.ownerUsername);
    final updated = [
      peer,
      ...existing.where((p) => p.username != peer.username),
    ];
    final prefs = await _getPrefs();
    if (prefs != null) {
      try {
        await prefs
            .setString(
              'peers_${peer.ownerUsername}',
              jsonEncode(updated.map((e) => e.toDb()).toList()),
            )
            .timeout(_ioTimeout);
      } catch (_) {}
    }
  }

  Future<void> markAllPeersOffline(String ownerUsername) async {
    for (final entry in _memPeers.entries.toList()) {
      if (entry.value.ownerUsername == ownerUsername) {
        final p = entry.value;
        _memPeers[entry.key] = PeerContact(
          ownerUsername: p.ownerUsername,
          username: p.username,
          displayName: p.displayName,
          publicKeyBase64: p.publicKeyBase64,
          avatarBase64: p.avatarBase64,
          isFriend: p.isFriend,
          reachability: PeerReachability.offline,
          hopCount: 0,
          lastIpAddress: p.lastIpAddress,
          deviceAddress: p.deviceAddress,
          lastMessagePreview: p.lastMessagePreview,
          lastSeenMs: p.lastSeenMs,
          unreadCount: p.unreadCount,
        );
      }
    }

    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .update(
              'peers',
              {
                'reachability': PeerReachability.offline.name,
                'hop_count': 0,
                'via_peer_name': null,
              },
              where: 'owner_username = ?',
              whereArgs: [ownerUsername],
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      try {
        final existing = await getPeers(ownerUsername);
        final updated = existing
            .map(
              (p) => PeerContact(
                ownerUsername: p.ownerUsername,
                username: p.username,
                displayName: p.displayName,
                publicKeyBase64: p.publicKeyBase64,
                avatarBase64: p.avatarBase64,
                isFriend: p.isFriend,
                reachability: PeerReachability.offline,
                hopCount: 0,
                lastIpAddress: p.lastIpAddress,
                deviceAddress: p.deviceAddress,
                lastMessagePreview: p.lastMessagePreview,
                lastSeenMs: p.lastSeenMs,
                unreadCount: p.unreadCount,
              ),
            )
            .toList();
        await prefs
            .setString(
              'peers_$ownerUsername',
              jsonEncode(updated.map((e) => e.toDb()).toList()),
            )
            .timeout(_ioTimeout);
      } catch (_) {}
    }
  }

  Future<void> clearUnread(String ownerUsername, String peerUsername) async {
    final memKey = '$ownerUsername:$peerUsername';
    final mp = _memPeers[memKey];
    if (mp != null) {
      _memPeers[memKey] = PeerContact(
        ownerUsername: mp.ownerUsername,
        username: mp.username,
        displayName: mp.displayName,
        publicKeyBase64: mp.publicKeyBase64,
        avatarBase64: mp.avatarBase64,
        isFriend: mp.isFriend,
        reachability: mp.reachability,
        hopCount: mp.hopCount,
        viaPeerName: mp.viaPeerName,
        lastIpAddress: mp.lastIpAddress,
        deviceAddress: mp.deviceAddress,
        lastMessagePreview: mp.lastMessagePreview,
        lastSeenMs: mp.lastSeenMs,
        unreadCount: 0,
      );
    }

    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .update(
              'peers',
              {'unread_count': 0},
              where: 'owner_username = ? AND username = ?',
              whereArgs: [ownerUsername, peerUsername],
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<List<ChatMessage>> getMessages(
    String ownerUsername,
    String peerUsername,
  ) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'messages',
              where: 'owner_username = ? AND peer_username = ?',
              whereArgs: [ownerUsername, peerUsername],
              orderBy: 'timestamp ASC',
            )
            .timeout(_ioTimeout);
        return rows.map(ChatMessage.fromDb).toList();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return _memMessages
        .where(
          (m) =>
              m.ownerUsername == ownerUsername && m.peerUsername == peerUsername,
        )
        .toList();
  }

  Future<List<ChatMessage>> getPendingMessagesForPeer(
    String ownerUsername,
    String peerUsername,
  ) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'messages',
              where:
                  'owner_username = ? AND peer_username = ? AND is_outgoing = 1 AND status = ?',
              whereArgs: [
                ownerUsername,
                peerUsername,
                DeliveryStatus.pending.name,
              ],
              orderBy: 'timestamp ASC',
            )
            .timeout(_ioTimeout);
        return rows.map(ChatMessage.fromDb).toList();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return _memMessages
        .where(
          (m) =>
              m.ownerUsername == ownerUsername &&
              m.peerUsername == peerUsername &&
              m.isOutgoing &&
              m.status == DeliveryStatus.pending,
        )
        .toList();
  }

  Future<void> insertMessage(ChatMessage msg) async {
    if (!_memMessages.any((m) => m.id == msg.id)) {
      _memMessages.add(msg);
    }
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'messages',
              msg.toDb(),
              conflictAlgorithm: ConflictAlgorithm.ignore,
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> updateMessageDelivery({
    required String messageId,
    required DeliveryStatus status,
    required int hopCount,
    required String viaPath,
  }) async {
    final idx = _memMessages.indexWhere((m) => m.id == messageId);
    if (idx != -1) {
      final prev = _memMessages[idx];
      _memMessages[idx] = ChatMessage(
        id: prev.id,
        ownerUsername: prev.ownerUsername,
        peerUsername: prev.peerUsername,
        senderId: prev.senderId,
        receiverId: prev.receiverId,
        content: prev.content,
        kind: prev.kind,
        mediaLocalPath: prev.mediaLocalPath,
        timestamp: prev.timestamp,
        isOutgoing: prev.isOutgoing,
        status: status,
        hopCount: hopCount,
        viaPath: viaPath,
      );
    }

    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .update(
              'messages',
              {
                'status': status.name,
                'hop_count': hopCount,
                'via_path': viaPath,
              },
              where: 'id = ?',
              whereArgs: [messageId],
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> updateMessageMedia({
    required String messageId,
    required String mediaLocalPath,
    required DeliveryStatus status,
  }) async {
    final idx = _memMessages.indexWhere((m) => m.id == messageId);
    if (idx != -1) {
      final prev = _memMessages[idx];
      _memMessages[idx] = ChatMessage(
        id: prev.id,
        ownerUsername: prev.ownerUsername,
        peerUsername: prev.peerUsername,
        senderId: prev.senderId,
        receiverId: prev.receiverId,
        content: prev.content,
        kind: prev.kind,
        mediaLocalPath: mediaLocalPath,
        timestamp: prev.timestamp,
        isOutgoing: prev.isOutgoing,
        status: status,
        hopCount: prev.hopCount,
        viaPath: prev.viaPath,
      );
    }

    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .update(
              'messages',
              {
                'media_local_path': mediaLocalPath,
                'status': status.name,
              },
              where: 'id = ?',
              whereArgs: [messageId],
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> deleteMessage({
    required String ownerUsername,
    required String peerUsername,
    required String messageId,
  }) async {
    final existing = await getMessages(ownerUsername, peerUsername);
    for (final m in existing) {
      if (m.id == messageId && m.mediaLocalPath != null) {
        await _deleteMediaFiles(m.mediaLocalPath!);
      }
    }
    _memMessages.removeWhere((m) => m.id == messageId);

    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .delete(
              'messages',
              where: 'id = ? AND owner_username = ?',
              whereArgs: [messageId, ownerUsername],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final remaining = await getMessages(ownerUsername, peerUsername);
    final preview = remaining.isEmpty ? '' : remaining.last.content;
    await _updatePeerPreview(ownerUsername, peerUsername, preview);
  }

  Future<void> clearChatMessages({
    required String ownerUsername,
    required String peerUsername,
  }) async {
    final existing = await getMessages(ownerUsername, peerUsername);
    for (final m in existing) {
      if (m.mediaLocalPath != null) {
        await _deleteMediaFiles(m.mediaLocalPath!);
      }
    }
    _memMessages.removeWhere(
      (m) => m.ownerUsername == ownerUsername && m.peerUsername == peerUsername,
    );

    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .delete(
              'messages',
              where: 'owner_username = ? AND peer_username = ?',
              whereArgs: [ownerUsername, peerUsername],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    await _updatePeerPreview(ownerUsername, peerUsername, '', clearUnread: true);
  }

  Future<void> deletePeerAndChat({
    required String ownerUsername,
    required String peerUsername,
  }) async {
    await clearChatMessages(
      ownerUsername: ownerUsername,
      peerUsername: peerUsername,
    );
    _memPeers.remove('$ownerUsername:$peerUsername');

    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .delete(
              'peers',
              where: 'owner_username = ? AND username = ?',
              whereArgs: [ownerUsername, peerUsername],
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final prefs = await _getPrefs();
    if (prefs != null) {
      try {
        final existing = await getPeers(ownerUsername);
        final updated =
            existing.where((p) => p.username != peerUsername).toList();
        await prefs
            .setString(
              'peers_$ownerUsername',
              jsonEncode(updated.map((e) => e.toDb()).toList()),
            )
            .timeout(_ioTimeout);
      } catch (_) {}
    }
  }

  Future<void> _updatePeerPreview(
    String ownerUsername,
    String peerUsername,
    String preview, {
    bool clearUnread = false,
  }) async {
    final memKey = '$ownerUsername:$peerUsername';
    final mp = _memPeers[memKey];
    if (mp != null) {
      _memPeers[memKey] = PeerContact(
        ownerUsername: mp.ownerUsername,
        username: mp.username,
        displayName: mp.displayName,
        publicKeyBase64: mp.publicKeyBase64,
        avatarBase64: mp.avatarBase64,
        isFriend: mp.isFriend,
        reachability: mp.reachability,
        hopCount: mp.hopCount,
        viaPeerName: mp.viaPeerName,
        lastIpAddress: mp.lastIpAddress,
        deviceAddress: mp.deviceAddress,
        lastMessagePreview: preview,
        lastSeenMs: mp.lastSeenMs,
        unreadCount: clearUnread ? 0 : mp.unreadCount,
      );
    }

    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .update(
              'peers',
              {
                'last_message_preview': preview,
                if (clearUnread) 'unread_count': 0,
              },
              where: 'owner_username = ? AND username = ?',
              whereArgs: [ownerUsername, peerUsername],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> _deleteMediaFiles(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
      final thumb = File('$path.thumb.jpg');
      if (await thumb.exists()) await thumb.delete();
    } catch (_) {}
  }
}
