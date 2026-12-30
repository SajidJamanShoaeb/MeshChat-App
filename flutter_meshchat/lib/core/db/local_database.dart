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
  final Map<String, MeshGroup> _memGroups = {};
  final Map<String, PendingRelayEntry> _memRelayQueue = {};
  final Map<String, MeshStory> _memStories = {};
  final Map<String, BlockedPeer> _memBlocked = {};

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
        version: 8,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE local_accounts (
              username TEXT PRIMARY KEY,
              display_name TEXT NOT NULL,
              password_hash TEXT NOT NULL,
              password_salt TEXT NOT NULL,
              public_key TEXT NOT NULL,
              private_key TEXT NOT NULL,
              signing_public_key TEXT NOT NULL DEFAULT '',
              signing_private_key TEXT NOT NULL DEFAULT '',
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
              signing_public_key TEXT NOT NULL DEFAULT '',
              avatar_base64 TEXT NOT NULL DEFAULT '',
              is_friend INTEGER NOT NULL DEFAULT 0,
              reachability TEXT NOT NULL DEFAULT 'offline',
              hop_count INTEGER NOT NULL DEFAULT 0,
              via_peer_name TEXT,
              wifi_ip TEXT,
              ble_device_id TEXT,
              last_ip TEXT,
              device_address TEXT,
              last_message_preview TEXT NOT NULL DEFAULT '',
              last_seen_ms INTEGER NOT NULL,
              unread_count INTEGER NOT NULL DEFAULT 0,
              is_muted INTEGER NOT NULL DEFAULT 0,
              is_blocked INTEGER NOT NULL DEFAULT 0,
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
              via_path TEXT NOT NULL DEFAULT '',
              file_size_bytes INTEGER NOT NULL DEFAULT 0,
              is_downloaded INTEGER NOT NULL DEFAULT 0,
              downloaded_path TEXT,
              reactions_json TEXT NOT NULL DEFAULT '{}',
              reply_to_id TEXT,
              reply_to_sender TEXT,
              reply_to_preview TEXT,
              read_at_ms INTEGER NOT NULL DEFAULT 0,
              is_edited INTEGER NOT NULL DEFAULT 0,
              is_deleted INTEGER NOT NULL DEFAULT 0,
              is_pinned INTEGER NOT NULL DEFAULT 0,
              metadata_json TEXT
            )
          ''');

          await db.execute('''
            CREATE TABLE app_settings (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE groups (
              group_id TEXT NOT NULL,
              owner_username TEXT NOT NULL,
              group_name TEXT NOT NULL,
              creator_username TEXT NOT NULL DEFAULT '',
              admin_peer_id TEXT NOT NULL DEFAULT '',
              members_json TEXT NOT NULL,
              last_message_preview TEXT NOT NULL DEFAULT '',
              last_activity_ms INTEGER NOT NULL,
              unread_count INTEGER NOT NULL DEFAULT 0,
              is_muted INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (owner_username, group_id)
            )
          ''');

          await db.execute('''
            CREATE TABLE pending_relay_queue (
              id TEXT PRIMARY KEY,
              owner_username TEXT NOT NULL,
              target_peer_id TEXT NOT NULL,
              packet_type TEXT NOT NULL,
              packet_json TEXT NOT NULL,
              media_local_path TEXT,
              created_at_ms INTEGER NOT NULL,
              expires_at_ms INTEGER NOT NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE stories (
              id TEXT PRIMARY KEY,
              owner_username TEXT NOT NULL,
              author_username TEXT NOT NULL,
              author_display_name TEXT NOT NULL DEFAULT '',
              author_avatar_base64 TEXT NOT NULL DEFAULT '',
              kind TEXT NOT NULL DEFAULT 'text',
              content TEXT NOT NULL DEFAULT '',
              bg_color INTEGER NOT NULL DEFAULT 4278939228,
              media_local_path TEXT,
              viewers_json TEXT NOT NULL DEFAULT '[]',
              created_at_ms INTEGER NOT NULL,
              expires_at_ms INTEGER NOT NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE blocked_peers (
              owner_username TEXT NOT NULL,
              blocked_username TEXT NOT NULL,
              display_name TEXT NOT NULL DEFAULT '',
              blocked_at_ms INTEGER NOT NULL,
              PRIMARY KEY (owner_username, blocked_username)
            )
          ''');
          await _createIndexes(db);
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
          if (oldVersion < 3) {
            try {
              await db.execute("ALTER TABLE peers ADD COLUMN wifi_ip TEXT");
            } catch (_) {}
            try {
              await db.execute("ALTER TABLE peers ADD COLUMN ble_device_id TEXT");
            } catch (_) {}
          }
          if (oldVersion < 4) {
            try {
              await db.execute('''
                CREATE TABLE IF NOT EXISTS groups (
                  group_id TEXT NOT NULL,
                  owner_username TEXT NOT NULL,
                  group_name TEXT NOT NULL,
                  creator_username TEXT NOT NULL DEFAULT '',
                  members_json TEXT NOT NULL,
                  last_message_preview TEXT NOT NULL DEFAULT '',
                  last_activity_ms INTEGER NOT NULL,
                  unread_count INTEGER NOT NULL DEFAULT 0,
                  PRIMARY KEY (owner_username, group_id)
                )
              ''');
            } catch (_) {}
            try {
              await db.execute('''
                CREATE TABLE IF NOT EXISTS pending_relay_queue (
                  id TEXT PRIMARY KEY,
                  owner_username TEXT NOT NULL,
                  target_peer_id TEXT NOT NULL,
                  packet_type TEXT NOT NULL,
                  packet_json TEXT NOT NULL,
                  media_local_path TEXT,
                  created_at_ms INTEGER NOT NULL,
                  expires_at_ms INTEGER NOT NULL
                )
              ''');
            } catch (_) {}
          }
          if (oldVersion < 5) {
            final alterStmts = [
              "ALTER TABLE peers ADD COLUMN is_muted INTEGER NOT NULL DEFAULT 0",
              "ALTER TABLE groups ADD COLUMN is_muted INTEGER NOT NULL DEFAULT 0",
              "ALTER TABLE messages ADD COLUMN file_size_bytes INTEGER NOT NULL DEFAULT 0",
              "ALTER TABLE messages ADD COLUMN is_downloaded INTEGER NOT NULL DEFAULT 0",
              "ALTER TABLE messages ADD COLUMN downloaded_path TEXT",
              "ALTER TABLE messages ADD COLUMN reactions_json TEXT NOT NULL DEFAULT '{}'",
              "ALTER TABLE messages ADD COLUMN reply_to_id TEXT",
              "ALTER TABLE messages ADD COLUMN reply_to_sender TEXT",
              "ALTER TABLE messages ADD COLUMN reply_to_preview TEXT",
              "ALTER TABLE messages ADD COLUMN read_at_ms INTEGER NOT NULL DEFAULT 0",
              "ALTER TABLE messages ADD COLUMN is_edited INTEGER NOT NULL DEFAULT 0",
              "ALTER TABLE messages ADD COLUMN is_deleted INTEGER NOT NULL DEFAULT 0",
              "ALTER TABLE messages ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0",
              "ALTER TABLE messages ADD COLUMN metadata_json TEXT",
            ];
            for (final sql in alterStmts) {
              try {
                await db.execute(sql);
              } catch (_) {}
            }
            try {
              await db.execute('''
                CREATE TABLE IF NOT EXISTS stories (
                  id TEXT PRIMARY KEY,
                  owner_username TEXT NOT NULL,
                  author_username TEXT NOT NULL,
                  author_display_name TEXT NOT NULL DEFAULT '',
                  author_avatar_base64 TEXT NOT NULL DEFAULT '',
                  kind TEXT NOT NULL DEFAULT 'text',
                  content TEXT NOT NULL DEFAULT '',
                  bg_color INTEGER NOT NULL DEFAULT 4278939228,
                  media_local_path TEXT,
                  viewers_json TEXT NOT NULL DEFAULT '[]',
                  created_at_ms INTEGER NOT NULL,
                  expires_at_ms INTEGER NOT NULL
                )
              ''');
            } catch (_) {}
          }
          if (oldVersion < 6) {
            await _createIndexes(db);
          }
          if (oldVersion < 7) {
            final v7Alters = [
              "ALTER TABLE local_accounts ADD COLUMN signing_public_key TEXT NOT NULL DEFAULT ''",
              "ALTER TABLE local_accounts ADD COLUMN signing_private_key TEXT NOT NULL DEFAULT ''",
              "ALTER TABLE peers ADD COLUMN signing_public_key TEXT NOT NULL DEFAULT ''",
              "ALTER TABLE peers ADD COLUMN is_blocked INTEGER NOT NULL DEFAULT 0",
            ];
            for (final sql in v7Alters) {
              try {
                await db.execute(sql);
              } catch (_) {}
            }
            try {
              await db.execute('''
                CREATE TABLE IF NOT EXISTS blocked_peers (
                  owner_username TEXT NOT NULL,
                  blocked_username TEXT NOT NULL,
                  display_name TEXT NOT NULL DEFAULT '',
                  blocked_at_ms INTEGER NOT NULL,
                  PRIMARY KEY (owner_username, blocked_username)
                )
              ''');
            } catch (_) {}
          }
          if (oldVersion < 8) {
            try {
              await db.execute(
                "ALTER TABLE groups ADD COLUMN admin_peer_id TEXT NOT NULL DEFAULT ''",
              );
            } catch (_) {}
            try {
              await db.execute(
                "UPDATE groups SET admin_peer_id = LOWER(creator_username) WHERE admin_peer_id = ''",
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

  Future<void> _createIndexes(DatabaseExecutor db) async {
    const indexStmts = [
      'CREATE INDEX IF NOT EXISTS idx_peers_owner_friend_seen ON peers (owner_username, is_friend DESC, last_seen_ms DESC)',
      'CREATE INDEX IF NOT EXISTS idx_peers_owner_name ON peers (owner_username, display_name COLLATE NOCASE)',
      'CREATE INDEX IF NOT EXISTS idx_messages_owner_peer_ts ON messages (owner_username, peer_username, timestamp DESC)',
      'CREATE INDEX IF NOT EXISTS idx_groups_owner_activity ON groups (owner_username, last_activity_ms DESC)',
    ];
    for (final sql in indexStmts) {
      try {
        await db.execute(sql);
      } catch (_) {}
    }
  }

  void _trimMemMessages() {
    if (_memMessages.length > 400) {
      _memMessages.removeRange(0, _memMessages.length - 400);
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
              orderBy: 'is_friend DESC, LOWER(username) ASC',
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

  Future<List<PeerContact>> getPeersPage(
    String ownerUsername, {
    int limit = 50,
    int offset = 0,
    bool? friendsOnly,
    String searchQuery = '',
  }) async {
    final cleanQ = searchQuery.trim().toLowerCase();
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final whereBuf = StringBuffer('owner_username = ?');
        final args = <Object?>[ownerUsername];
        if (friendsOnly != null) {
          whereBuf.write(' AND is_friend = ?');
          args.add(friendsOnly ? 1 : 0);
        }
        if (cleanQ.isNotEmpty) {
          whereBuf.write(
            ' AND (LOWER(display_name) LIKE ? OR LOWER(username) LIKE ?)',
          );
          final like = '%$cleanQ%';
          args..add(like)..add(like);
        }
        final rows = await db
            .query(
              'peers',
              where: whereBuf.toString(),
              whereArgs: args,
              orderBy: 'is_friend DESC, LOWER(username) ASC',
              limit: limit,
              offset: offset,
            )
            .timeout(_ioTimeout);
        return rows.map(PeerContact.fromDb).toList();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final all = (await getPeers(ownerUsername)).where((p) {
      if (friendsOnly != null && p.isFriend != friendsOnly) return false;
      if (cleanQ.isNotEmpty &&
          !p.displayName.toLowerCase().contains(cleanQ) &&
          !p.username.toLowerCase().contains(cleanQ) &&
          !p.shortTag.toLowerCase().contains(cleanQ)) {
        return false;
      }
      return true;
    }).toList();
    if (offset >= all.length) return const [];
    final end = (offset + limit) > all.length ? all.length : (offset + limit);
    return all.sublist(offset, end);
  }

  Future<int> getPeersCount(
    String ownerUsername, {
    bool? friendsOnly,
    String searchQuery = '',
  }) async {
    final cleanQ = searchQuery.trim().toLowerCase();
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final whereBuf = StringBuffer('WHERE owner_username = ?');
        final args = <Object?>[ownerUsername];
        if (friendsOnly != null) {
          whereBuf.write(' AND is_friend = ?');
          args.add(friendsOnly ? 1 : 0);
        }
        if (cleanQ.isNotEmpty) {
          whereBuf.write(
            ' AND (LOWER(display_name) LIKE ? OR LOWER(username) LIKE ?)',
          );
          final like = '%$cleanQ%';
          args..add(like)..add(like);
        }
        final rows = await db
            .rawQuery(
              'SELECT COUNT(*) AS cnt FROM peers $whereBuf',
              args,
            )
            .timeout(_ioTimeout);
        if (rows.isNotEmpty) {
          return (rows.first['cnt'] as num?)?.toInt() ?? 0;
        }
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return (await getPeersPage(
      ownerUsername,
      limit: 100000,
      offset: 0,
      friendsOnly: friendsOnly,
      searchQuery: cleanQ,
    ))
        .length;
  }

  Future<int> pruneStaleCrowdPeers(
    String ownerUsername, {
    int olderThanMs = 24 * 60 * 60 * 1000,
  }) async {
    final cutoff = DateTime.now().millisecondsSinceEpoch - olderThanMs;
    _memPeers.removeWhere(
      (_, p) =>
          p.ownerUsername == ownerUsername &&
          !p.isFriend &&
          p.reachability == PeerReachability.offline &&
          p.lastSeenMs < cutoff,
    );
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        return await db
            .delete(
              'peers',
              where:
                  "owner_username = ? AND is_friend = 0 AND reachability = 'offline' AND last_seen_ms < ?",
              whereArgs: [ownerUsername, cutoff],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return 0;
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
    var effectivePeer = peer;
    final memExisting = _memPeers['${peer.ownerUsername}:${peer.username}'];
    if (memExisting != null &&
        ((peer.signingPublicKeyBase64.isEmpty &&
                memExisting.signingPublicKeyBase64.isNotEmpty) ||
            (!peer.isBlocked && memExisting.isBlocked))) {
      effectivePeer = peer.copyWith(
        signingPublicKeyBase64: peer.signingPublicKeyBase64.isEmpty
            ? memExisting.signingPublicKeyBase64
            : peer.signingPublicKeyBase64,
        isBlocked: peer.isBlocked || memExisting.isBlocked,
      );
    }
    _memPeers['${effectivePeer.ownerUsername}:${effectivePeer.username}'] =
        effectivePeer;
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        if (effectivePeer.signingPublicKeyBase64.isEmpty ||
            !effectivePeer.isBlocked) {
          final existingRows = await db
              .query(
                'peers',
                columns: ['signing_public_key', 'is_blocked'],
                where: 'owner_username = ? AND username = ?',
                whereArgs: [effectivePeer.ownerUsername, effectivePeer.username],
                limit: 1,
              )
              .timeout(_ioTimeout);
          if (existingRows.isNotEmpty) {
            final rowKey =
                (existingRows.first['signing_public_key'] as String?) ?? '';
            final rowBlocked =
                ((existingRows.first['is_blocked'] as int?) ?? 0) == 1;
            if ((effectivePeer.signingPublicKeyBase64.isEmpty &&
                    rowKey.isNotEmpty) ||
                (!effectivePeer.isBlocked && rowBlocked)) {
              effectivePeer = effectivePeer.copyWith(
                signingPublicKeyBase64:
                    effectivePeer.signingPublicKeyBase64.isEmpty
                        ? rowKey
                        : effectivePeer.signingPublicKeyBase64,
                isBlocked: effectivePeer.isBlocked || rowBlocked,
              );
              _memPeers[
                  '${effectivePeer.ownerUsername}:${effectivePeer.username}'] = effectivePeer;
            }
          }
        }
        await db
            .insert(
              'peers',
              effectivePeer.toDb(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }

    final existing = await getPeers(effectivePeer.ownerUsername);
    final updated = [
      effectivePeer,
      ...existing.where((p) => p.username != effectivePeer.username),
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
        _memPeers[entry.key] = entry.value.copyWith(
          reachability: PeerReachability.offline,
          hopCount: 0,
          clearViaPeerName: true,
          clearWifiIp: true,
          clearBleDeviceId: true,
          clearDeviceAddress: true,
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
                'wifi_ip': null,
                'ble_device_id': null,
                'last_ip': null,
                'device_address': null,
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
              (p) => p.copyWith(
                reachability: PeerReachability.offline,
                hopCount: 0,
                clearViaPeerName: true,
                clearWifiIp: true,
                clearBleDeviceId: true,
                clearDeviceAddress: true,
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
      _memPeers[memKey] = mp.copyWith(unreadCount: 0);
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

  Future<List<ChatMessage>> getMessagesPage(
    String ownerUsername,
    String peerUsername, {
    int limit = 80,
    int offset = 0,
  }) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'messages',
              where: 'owner_username = ? AND peer_username = ?',
              whereArgs: [ownerUsername, peerUsername],
              orderBy: 'timestamp DESC',
              limit: limit,
              offset: offset,
            )
            .timeout(_ioTimeout);
        return rows.map(ChatMessage.fromDb).toList().reversed.toList();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    final all = _memMessages
        .where(
          (m) =>
              m.ownerUsername == ownerUsername && m.peerUsername == peerUsername,
        )
        .toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final end = (all.length - offset).clamp(0, all.length);
    final start = (end - limit).clamp(0, end);
    return all.sublist(start, end);
  }

  Future<int> getMessagesCount(
    String ownerUsername,
    String peerUsername,
  ) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .rawQuery(
              'SELECT COUNT(*) AS cnt FROM messages WHERE owner_username = ? AND peer_username = ?',
              [ownerUsername, peerUsername],
            )
            .timeout(_ioTimeout);
        if (rows.isNotEmpty) {
          return (rows.first['cnt'] as num?)?.toInt() ?? 0;
        }
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return _memMessages
        .where(
          (m) =>
              m.ownerUsername == ownerUsername && m.peerUsername == peerUsername,
        )
        .length;
  }

  Future<List<ChatMessage>> searchMessages(
    String ownerUsername,
    String peerUsername,
    String query, {
    int limit = 100,
  }) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'messages',
              where:
                  'owner_username = ? AND peer_username = ? AND LOWER(content) LIKE ?',
              whereArgs: [ownerUsername, peerUsername, '%$q%'],
              orderBy: 'timestamp ASC',
              limit: limit,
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
              m.content.toLowerCase().contains(q),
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

  Future<Set<String>> getAllPendingPeerUsernames(String ownerUsername) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'messages',
              columns: ['peer_username'],
              distinct: true,
              where: 'owner_username = ? AND is_outgoing = 1 AND status = ?',
              whereArgs: [ownerUsername, DeliveryStatus.pending.name],
            )
            .timeout(_ioTimeout);
        return rows
            .map((r) => (r['peer_username'] as String? ?? '').trim().toLowerCase())
            .where((u) => u.isNotEmpty)
            .toSet();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return _memMessages
        .where(
          (m) =>
              m.ownerUsername == ownerUsername &&
              m.isOutgoing &&
              m.status == DeliveryStatus.pending,
        )
        .map((m) => m.peerUsername.trim().toLowerCase())
        .where((u) => u.isNotEmpty)
        .toSet();
  }

  Future<void> insertMessage(ChatMessage msg) async {
    if (!_memMessages.any((m) => m.id == msg.id)) {
      _memMessages.add(msg);
      _trimMemMessages();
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
      _memMessages[idx] = _memMessages[idx].copyWith(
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
    int? fileSizeBytes,
  }) async {
    final idx = _memMessages.indexWhere((m) => m.id == messageId);
    if (idx != -1) {
      _memMessages[idx] = _memMessages[idx].copyWith(
        mediaLocalPath: mediaLocalPath,
        status: status,
        fileSizeBytes: fileSizeBytes ?? _memMessages[idx].fileSizeBytes,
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
                if (fileSizeBytes != null) 'file_size_bytes': fileSizeBytes,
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

  Future<ChatMessage?> getMessageById(
    String ownerUsername,
    String messageId,
  ) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'messages',
              where: 'owner_username = ? AND id = ?',
              whereArgs: [ownerUsername, messageId],
              limit: 1,
            )
            .timeout(_ioTimeout);
        if (rows.isEmpty) return null;
        return ChatMessage.fromDb(rows.first);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    for (final m in _memMessages) {
      if (m.ownerUsername == ownerUsername && m.id == messageId) return m;
    }
    return null;
  }

  Future<void> updateMessage(ChatMessage msg) async {
    final idx = _memMessages.indexWhere((m) => m.id == msg.id);
    if (idx != -1) {
      _memMessages[idx] = msg;
    } else {
      _memMessages.add(msg);
    }
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'messages',
              msg.toDb(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> markOutgoingMessagesRead({
    required String ownerUsername,
    required String peerUsername,
    required int readAtMs,
    List<String>? messageIds,
  }) async {
    for (var i = 0; i < _memMessages.length; i++) {
      final m = _memMessages[i];
      final matchesPeer = m.ownerUsername == ownerUsername &&
          m.peerUsername == peerUsername &&
          m.isOutgoing;
      final matchesId =
          messageIds == null || messageIds.isEmpty || messageIds.contains(m.id);
      if (matchesPeer && matchesId && m.status != DeliveryStatus.read) {
        _memMessages[i] = m.copyWith(
          status: DeliveryStatus.read,
          readAtMs: readAtMs,
        );
      }
    }
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        if (messageIds != null && messageIds.isNotEmpty) {
          final placeholders = List.filled(messageIds.length, '?').join(',');
          await db
              .update(
                'messages',
                {
                  'status': DeliveryStatus.read.name,
                  'read_at_ms': readAtMs,
                },
                where: 'owner_username = ? AND id IN ($placeholders)',
                whereArgs: [ownerUsername, ...messageIds],
              )
              .timeout(_ioTimeout);
        } else {
          await db
              .update(
                'messages',
                {
                  'status': DeliveryStatus.read.name,
                  'read_at_ms': readAtMs,
                },
                where:
                    'owner_username = ? AND peer_username = ? AND is_outgoing = 1 AND status != ?',
                whereArgs: [
                  ownerUsername,
                  peerUsername,
                  DeliveryStatus.read.name,
                ],
              )
              .timeout(_ioTimeout);
        }
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<List<ChatMessage>> getSharedMediaAndFiles(
    String ownerUsername,
    String peerUsername,
  ) async {
    final all = await getMessages(ownerUsername, peerUsername);
    return all
        .where(
          (m) =>
              !m.isDeleted &&
              (m.kind == MessageKind.image ||
                  m.kind == MessageKind.video ||
                  m.kind == MessageKind.audio ||
                  m.kind == MessageKind.file),
        )
        .toList();
  }

  Future<void> setPeerMuted(
    String ownerUsername,
    String peerUsername,
    bool muted,
  ) async {
    final key = '$ownerUsername:$peerUsername';
    final mp = _memPeers[key];
    if (mp != null) _memPeers[key] = mp.copyWith(isMuted: muted);
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .update(
              'peers',
              {'is_muted': muted ? 1 : 0},
              where: 'owner_username = ? AND username = ?',
              whereArgs: [ownerUsername, peerUsername],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> setGroupMuted(
    String ownerUsername,
    String groupId,
    bool muted,
  ) async {
    final key = '$ownerUsername:$groupId';
    final mg = _memGroups[key];
    if (mg != null) _memGroups[key] = mg.copyWith(isMuted: muted);
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .update(
              'groups',
              {'is_muted': muted ? 1 : 0},
              where: 'owner_username = ? AND group_id = ?',
              whereArgs: [ownerUsername, groupId],
            )
            .timeout(_ioTimeout);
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
      _memPeers[memKey] = mp.copyWith(
        lastMessagePreview: preview,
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

  Future<List<MeshGroup>> getGroups(String ownerUsername) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'groups',
              where: 'owner_username = ?',
              whereArgs: [ownerUsername],
              orderBy: 'last_activity_ms DESC',
            )
            .timeout(_ioTimeout);
        final groups = <MeshGroup>[];
        for (final row in rows) {
          final group = MeshGroup.fromDb(row);
          groups.add(group);
          final rawJson = (row['members_json'] as String?) ?? '[]';
          final cleanJson = jsonEncode(group.members);
          if (rawJson != cleanJson) {
            try {
              await db
                  .update(
                    'groups',
                    {'members_json': cleanJson},
                    where: 'owner_username = ? AND group_id = ?',
                    whereArgs: [ownerUsername, group.groupId],
                  )
                  .timeout(_ioTimeout);
            } catch (_) {}
          }
        }
        return groups;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return _memGroups.values
        .where((g) => g.ownerUsername == ownerUsername)
        .map((g) => g.copyWith(members: MeshGroup.sanitizeMembers(g.members)))
        .toList()
      ..sort((a, b) => b.lastActivityMs.compareTo(a.lastActivityMs));
  }

  Future<MeshGroup?> getGroup(String ownerUsername, String groupId) async {
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'groups',
              where: 'owner_username = ? AND group_id = ?',
              whereArgs: [ownerUsername, groupId],
              limit: 1,
            )
            .timeout(_ioTimeout);
        if (rows.isEmpty) return null;
        final row = rows.first;
        final group = MeshGroup.fromDb(row);
        final rawJson = (row['members_json'] as String?) ?? '[]';
        final cleanJson = jsonEncode(group.members);
        if (rawJson != cleanJson) {
          try {
            await db
                .update(
                  'groups',
                  {'members_json': cleanJson},
                  where: 'owner_username = ? AND group_id = ?',
                  whereArgs: [ownerUsername, groupId],
                )
                .timeout(_ioTimeout);
          } catch (_) {}
        }
        return group;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    final mem = _memGroups['$ownerUsername:$groupId'];
    return mem?.copyWith(members: MeshGroup.sanitizeMembers(mem.members));
  }

  Future<void> upsertGroup(MeshGroup group) async {
    final cleanGroup = group.copyWith(
      members: MeshGroup.sanitizeMembers(group.members),
    );
    _memGroups['${cleanGroup.ownerUsername}:${cleanGroup.groupId}'] = cleanGroup;
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'groups',
              cleanGroup.toDb(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
        return;
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> clearGroupUnread(String ownerUsername, String groupId) async {
    final key = '$ownerUsername:$groupId';
    final mg = _memGroups[key];
    if (mg != null) {
      _memGroups[key] = mg.copyWith(unreadCount: 0);
    }
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .update(
              'groups',
              {'unread_count': 0},
              where: 'owner_username = ? AND group_id = ?',
              whereArgs: [ownerUsername, groupId],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> deleteGroupAndChat({
    required String ownerUsername,
    required String groupId,
  }) async {
    await clearChatMessages(
      ownerUsername: ownerUsername,
      peerUsername: 'group:$groupId',
    );
    _memGroups.remove('$ownerUsername:$groupId');
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .delete(
              'groups',
              where: 'owner_username = ? AND group_id = ?',
              whereArgs: [ownerUsername, groupId],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> enqueuePendingRelay(PendingRelayEntry entry) async {
    _memRelayQueue[entry.id] = entry;
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'pending_relay_queue',
              entry.toDb(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<List<PendingRelayEntry>> getPendingRelayQueue(
    String ownerUsername,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _memRelayQueue.removeWhere((_, e) => e.expiresAtMs < now);
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .delete(
              'pending_relay_queue',
              where: 'expires_at_ms < ?',
              whereArgs: [now],
            )
            .timeout(_ioTimeout);
        final rows = await db
            .query(
              'pending_relay_queue',
              where: 'owner_username = ?',
              whereArgs: [ownerUsername],
              orderBy: 'created_at_ms ASC',
            )
            .timeout(_ioTimeout);
        return rows.map(PendingRelayEntry.fromDb).toList();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return _memRelayQueue.values
        .where((e) => e.ownerUsername == ownerUsername && !e.isExpired)
        .toList()
      ..sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
  }

  Future<void> removePendingRelay(String id) async {
    _memRelayQueue.remove(id);
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .delete(
              'pending_relay_queue',
              where: 'id = ?',
              whereArgs: [id],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> upsertStory(MeshStory story) async {
    _memStories[story.id] = story;
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'stories',
              story.toDb(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<List<MeshStory>> getActiveStories(String ownerUsername) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _memStories.removeWhere((_, s) => s.expiresAtMs < now);
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .delete(
              'stories',
              where: 'expires_at_ms < ?',
              whereArgs: [now],
            )
            .timeout(_ioTimeout);
        final rows = await db
            .query(
              'stories',
              where: 'owner_username = ? AND expires_at_ms >= ?',
              whereArgs: [ownerUsername, now],
              orderBy: 'created_at_ms DESC',
            )
            .timeout(_ioTimeout);
        return rows.map(MeshStory.fromDb).toList();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return _memStories.values
        .where((s) => s.ownerUsername == ownerUsername && !s.isExpired)
        .toList()
      ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
  }

  Future<void> addStoryViewer({
    required String ownerUsername,
    required String storyId,
    required String viewerUsername,
  }) async {
    final cleanViewer = viewerUsername.trim().toLowerCase();
    if (cleanViewer.isEmpty) return;
    final stories = await getActiveStories(ownerUsername);
    for (final s in stories) {
      if (s.id == storyId && !s.viewers.contains(cleanViewer)) {
        await upsertStory(s.copyWith(viewers: [...s.viewers, cleanViewer]));
        break;
      }
    }
  }

  Future<void> blockPeer({
    required String ownerUsername,
    required String blockedUsername,
    String displayName = '',
  }) async {
    final cleanOwner = ownerUsername.trim().toLowerCase();
    final cleanTarget = blockedUsername.trim().toLowerCase();
    if (cleanOwner.isEmpty || cleanTarget.isEmpty) return;
    final entry = BlockedPeer(
      ownerUsername: cleanOwner,
      blockedUsername: cleanTarget,
      displayName: displayName.trim().isNotEmpty ? displayName.trim() : cleanTarget,
      blockedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _memBlocked['$cleanOwner|$cleanTarget'] = entry;
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .insert(
              'blocked_peers',
              entry.toDb(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            )
            .timeout(_ioTimeout);
        await db
            .update(
              'peers',
              {'is_blocked': 1, 'is_friend': 0, 'reachability': 'offline'},
              where: 'owner_username = ? AND username = ?',
              whereArgs: [ownerUsername, cleanTarget],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<void> unblockPeer({
    required String ownerUsername,
    required String blockedUsername,
  }) async {
    final cleanOwner = ownerUsername.trim().toLowerCase();
    final cleanTarget = blockedUsername.trim().toLowerCase();
    _memBlocked.remove('$cleanOwner|$cleanTarget');
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        await db
            .delete(
              'blocked_peers',
              where: 'owner_username = ? AND blocked_username = ?',
              whereArgs: [cleanOwner, cleanTarget],
            )
            .timeout(_ioTimeout);
        await db
            .update(
              'peers',
              {'is_blocked': 0},
              where: 'owner_username = ? AND username = ?',
              whereArgs: [ownerUsername, cleanTarget],
            )
            .timeout(_ioTimeout);
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
  }

  Future<List<BlockedPeer>> getBlockedPeers(String ownerUsername) async {
    final cleanOwner = ownerUsername.trim().toLowerCase();
    final db = await _getSqliteDb();
    if (db != null) {
      try {
        final rows = await db
            .query(
              'blocked_peers',
              where: 'owner_username = ?',
              whereArgs: [cleanOwner],
              orderBy: 'blocked_at_ms DESC',
            )
            .timeout(_ioTimeout);
        return rows.map(BlockedPeer.fromDb).toList();
      } catch (_) {
        _sqliteUnavailable = true;
      }
    }
    return _memBlocked.values
        .where((e) => e.ownerUsername == cleanOwner)
        .toList()
      ..sort((a, b) => b.blockedAtMs.compareTo(a.blockedAtMs));
  }
}
