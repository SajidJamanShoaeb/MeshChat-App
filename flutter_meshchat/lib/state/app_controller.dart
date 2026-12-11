import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../core/crypto/crypto_service.dart';
import '../core/db/local_database.dart';
import '../core/media/image_compression_service.dart';
import '../models/mesh_models.dart';
import '../network/platform_bridge.dart';
import '../network/voice_call_engine.dart';
import '../network/wifi_mesh_engine.dart';

class AppController extends ChangeNotifier {
  final LocalDatabase db = LocalDatabase();
  late final VoiceCallEngine voiceCallEngine;
  late final WifiMeshEngine meshEngine;

  LocalAccount? _account;
  UserMeshSettings _settings = const UserMeshSettings();
  List<PeerContact> _peers = [];
  List<MeshGroup> _groups = [];
  List<ChatMessage> _activeMessages = [];
  String? _selectedPeerUsername;
  String? _selectedGroupId;
  String? _authError;
  bool _isBusy = false;
  bool _isForeground = true;
  bool _hasPermissions = true;
  bool _hardwarePromptRunning = false;
  bool _didAutoPromptThisSession = false;

  AppController() {
    voiceCallEngine = VoiceCallEngine()..addListener(notifyListeners);
    meshEngine = WifiMeshEngine(db: db, voiceCallEngine: voiceCallEngine)
      ..addListener(notifyListeners);
    meshEngine.onPeersUpdated = _reloadPeers;
    meshEngine.onGroupsUpdated = _reloadGroups;
    meshEngine.onMessagesUpdated = (convKey) {
      if (_selectedPeerUsername == convKey ||
          (_selectedGroupId != null && convKey == 'group:$_selectedGroupId')) {
        _reloadMessages(convKey);
      }
    };
  }

  LocalAccount? get account => _account;
  UserMeshSettings get settings => _settings;
  List<PeerContact> get peers => _peers;
  List<PeerContact> get friends => _peers.where((p) => p.isFriend).toList();
  List<MeshGroup> get groups => _groups;
  List<ChatMessage> get activeMessages => _activeMessages;
  String? get selectedPeerUsername => _selectedPeerUsername;
  String? get selectedGroupId => _selectedGroupId;
  String? get authError => _authError;
  bool get isBusy => _isBusy;

  /// Never shows the Android permission banner once permissions are granted
  /// OR while Wi-Fi/BLE mesh discovery is already actively running.
  bool get hasPermissions =>
      !Platform.isAndroid ||
      _hasPermissions ||
      meshEngine.isRunning ||
      meshEngine.discoveredPeers.isNotEmpty;

  PeerContact? get selectedPeer {
    if (_selectedPeerUsername == null) return null;
    for (final p in _peers) {
      if (p.username == _selectedPeerUsername) return p;
    }
    return null;
  }

  MeshGroup? get selectedGroup {
    if (_selectedGroupId == null) return null;
    for (final g in _groups) {
      if (g.groupId == _selectedGroupId) return g;
    }
    return null;
  }

  ThemeMode get themeMode {
    switch (_settings.themeOption) {
      case AppThemeOption.light:
        return ThemeMode.light;
      case AppThemeOption.dark:
        return ThemeMode.dark;
      case AppThemeOption.system:
        return ThemeMode.system;
    }
  }

  Future<void> initialize() async {
    try {
      await _loadSettings().timeout(const Duration(seconds: 3));
      final activeUsername = await db
          .getSetting('active_username')
          .timeout(const Duration(seconds: 3));
      if (activeUsername != null && activeUsername.isNotEmpty) {
        _account = await db
            .getAccount(activeUsername)
            .timeout(const Duration(seconds: 3));
      }
      _hasPermissions = await PlatformBridge.hasWifiMeshPermissions();
      if (_account != null) {
        await db.markAllPeersOffline(_account!.username);
        await _reloadPeers();
        await _reloadGroups();
      }
    } catch (_) {
      // Proceed cleanly to Auth screen if local startup checks fail
    } finally {
      notifyListeners();
    }
  }

  Future<void> requestPermissions() async {
    await ensureZeroFrictionStart(forceHardwarePrompt: true);
  }

  Future<void> scanMeshNow() async {
    if (!_settings.meshEnabled) {
      await updateSettings(_settings.copyWith(meshEnabled: true));
    }
    await ensureZeroFrictionStart(forceHardwarePrompt: true);
  }

  /// Zero-Friction Start:
  /// 1. Check & request runtime permissions (skipped on Windows/Linux)
  /// 2. Auto-prompt GPS/Location -> Wi-Fi -> Bluetooth ON (skipped on Windows/Linux)
  /// 3. Start Auto-Mesh & trigger discovery scan immediately
  Future<void> ensureZeroFrictionStart({bool forceHardwarePrompt = false}) async {
    if (_hardwarePromptRunning) return;
    _hardwarePromptRunning = true;
    try {
      if (Platform.isAndroid) {
        var permOk = await PlatformBridge.hasWifiMeshPermissions();
        if (!permOk) {
          permOk = await PlatformBridge.requestWifiMeshPermissions();
        }
        _hasPermissions = permOk || meshEngine.isRunning;
        notifyListeners();

        if (forceHardwarePrompt || !_didAutoPromptThisSession) {
          _didAutoPromptThisSession = true;
          await PlatformBridge.ensureHardwareServicesEnabled();
        }
      } else {
        _hasPermissions = true;
      }

      await _syncMeshSafely();
      if (_account != null && hasPermissions) {
        await meshEngine.manualScanBurst();
      }
    } catch (_) {
    } finally {
      _hardwarePromptRunning = false;
    }
  }

  Future<void> setAppForeground(bool foreground) async {
    _isForeground = foreground;
    if (foreground) {
      final latestPerm = await PlatformBridge.hasWifiMeshPermissions();
      if (latestPerm != _hasPermissions) {
        _hasPermissions = latestPerm;
        notifyListeners();
      }
    }
    unawaited(_syncMeshSafely());
  }

  Future<void> onAppDetached() async {
    _isForeground = false;
    try {
      await meshEngine.stopMesh().timeout(const Duration(milliseconds: 800));
    } catch (_) {}
  }

  Future<void> register({
    required String displayName,
    required String username,
    required String password,
    String avatarBase64 = '',
  }) async {
    final cleanUser = username.trim().toLowerCase().replaceAll(' ', '');
    final cleanName = displayName.trim();
    if (cleanName.isEmpty || cleanUser.length < 3 || password.length < 4) {
      _authError =
          'Enter display name, @username (3+ chars), password (4+ chars).';
      notifyListeners();
      return;
    }

    _isBusy = true;
    _authError = null;
    notifyListeners();

    try {
      final existing = await db.getAccount(cleanUser);
      if (existing != null) {
        _authError = 'Username @$cleanUser already exists on this device.';
        return;
      }

      final salt = CryptoService.generateSaltBase64();
      final results = await Future.wait<Object>([
        CryptoService.hashPassword(password, salt),
        CryptoService.generateEcKeyPair(),
      ]).timeout(const Duration(seconds: 3));

      final hash = results[0] as String;
      final keys = results[1] as EcKeyPairBundle;

      final account = LocalAccount(
        username: cleanUser,
        displayName: cleanName,
        passwordHash: hash,
        passwordSalt: salt,
        publicKeyBase64: keys.publicKeyBase64,
        privateKeyJson: keys.privateKeyJson,
        avatarBase64: avatarBase64,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );

      await db.saveAccount(account);
      await db.setSetting('active_username', account.username);

      // Immediately unlock UI & transition to Chats / Home screen (< 1s)
      _account = account;
      _isBusy = false;
      notifyListeners();

      unawaited(_reloadPeers());
      unawaited(_reloadGroups());
    } catch (e) {
      _authError = 'Could not create offline account ($e). Please try again.';
    } finally {
      if (_isBusy) {
        _isBusy = false;
        notifyListeners();
      }
    }
  }

  Future<void> login({
    required String username,
    required String password,
  }) async {
    final cleanUser = username.trim().toLowerCase().replaceAll(' ', '');
    _isBusy = true;
    _authError = null;
    notifyListeners();

    try {
      final existing = await db.getAccount(cleanUser);
      if (existing == null ||
          !await CryptoService.verifyPassword(
            password,
            existing.passwordSalt,
            existing.passwordHash,
          )) {
        _authError = 'Invalid offline credentials for @$cleanUser.';
        return;
      }

      await db.setSetting('active_username', existing.username);

      _account = existing;
      _isBusy = false;
      notifyListeners();

      unawaited(() async {
        await db.markAllPeersOffline(existing.username);
        await _reloadPeers();
        await _reloadGroups();
      }());
    } catch (e) {
      _authError = 'Offline login failed ($e).';
    } finally {
      if (_isBusy) {
        _isBusy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _syncMeshSafely() async {
    try {
      await meshEngine.syncState(
        account: _account,
        settings: _settings,
        isForeground: _isForeground,
      );
    } catch (_) {}
  }

  Future<void> updateDisplayName(String newName) async {
    final current = _account;
    final clean = newName.trim();
    if (current == null || clean.isEmpty) return;
    final updated = current.copyWith(displayName: clean);
    await db.saveAccount(updated);
    _account = updated;
    notifyListeners();
    unawaited(_syncMeshSafely());
  }

  Future<void> updateAvatarFromPath(String imagePath) async {
    final current = _account;
    if (current == null) return;
    final b64 = await ImageCompressionService.compressAvatarToBase64(imagePath);
    if (b64 == null) return;
    final updated = current.copyWith(avatarBase64: b64);
    await db.saveAccount(updated);
    _account = updated;
    notifyListeners();
    unawaited(_syncMeshSafely());
  }

  Future<void> clearAvatar() async {
    final current = _account;
    if (current == null) return;
    final updated = current.copyWith(avatarBase64: '');
    await db.saveAccount(updated);
    _account = updated;
    notifyListeners();
    unawaited(_syncMeshSafely());
  }

  Future<void> logout() async {
    try {
      await meshEngine.stopMesh().timeout(const Duration(milliseconds: 900));
    } catch (_) {}
    await db.setSetting('active_username', '');
    _account = null;
    _peers = [];
    _groups = [];
    _activeMessages = [];
    _selectedPeerUsername = null;
    _selectedGroupId = null;
    _didAutoPromptThisSession = false;
    notifyListeners();
  }

  Future<void> openChat(String peerUsername) async {
    _selectedGroupId = null;
    _selectedPeerUsername = peerUsername;
    meshEngine.setActiveChatPeer(peerUsername);
    notifyListeners();
    if (_account != null) {
      await db.clearUnread(_account!.username, peerUsername);
      await _reloadPeers();
      await _reloadMessages(peerUsername);
      final peer = selectedPeer;
      if (peer != null) {
        unawaited(meshEngine.ensureFriendConnected(peer));
      }
    }
  }

  Future<void> openGroupChat(String groupId) async {
    _selectedPeerUsername = null;
    _selectedGroupId = groupId;
    final convKey = 'group:$groupId';
    meshEngine.setActiveChatPeer(convKey);
    notifyListeners();
    if (_account != null) {
      await db.clearGroupUnread(_account!.username, groupId);
      await _reloadGroups();
      await _reloadMessages(convKey);
    }
  }

  void closeChat() {
    _selectedPeerUsername = null;
    _selectedGroupId = null;
    meshEngine.setActiveChatPeer(null);
    notifyListeners();
  }

  Future<void> addFriendAndOpen(PeerContact peer) async {
    if (_account == null) return;
    final prev = await db.getPeer(_account!.username, peer.username);
    final mergedWifi = peer.effectiveWifiIp ?? prev?.effectiveWifiIp;
    final mergedBle = peer.effectiveBleDeviceId ?? prev?.effectiveBleDeviceId;
    await db.upsertPeer(
      PeerContact(
        ownerUsername: _account!.username,
        username: peer.username,
        displayName: peer.displayName,
        publicKeyBase64: peer.publicKeyBase64.isNotEmpty
            ? peer.publicKeyBase64
            : (prev?.publicKeyBase64 ?? ''),
        avatarBase64: peer.avatarBase64.isNotEmpty
            ? peer.avatarBase64
            : (prev?.avatarBase64 ?? ''),
        isFriend: true,
        reachability: peer.reachability,
        hopCount: peer.hopCount,
        viaPeerName: peer.viaPeerName,
        wifiIp: mergedWifi,
        bleDeviceId: mergedBle,
        lastIpAddress: mergedWifi,
        deviceAddress: peer.deviceAddress ?? prev?.deviceAddress,
        lastMessagePreview: prev?.lastMessagePreview ?? peer.lastMessagePreview,
        lastSeenMs: peer.lastSeenMs,
      ),
    );
    await _reloadPeers();
    await openChat(peer.username);
  }

  Future<void> clearChat(String peerUsername) async {
    await meshEngine.clearChat(peerUsername);
    if (_selectedPeerUsername == peerUsername) {
      await _reloadMessages(peerUsername);
    }
    await _reloadPeers();
  }

  Future<void> deleteFriendAndChat(String peerUsername) async {
    await meshEngine.deleteFriendAndChat(peerUsername);
    if (_selectedPeerUsername == peerUsername) {
      closeChat();
    }
    await _reloadPeers();
  }

  Future<void> createGroup({
    required String groupName,
    required List<String> memberUsernames,
  }) async {
    final self = _account;
    if (self == null) return;
    final cleanName = groupName.trim();
    if (cleanName.isEmpty) return;

    final memberSet = <String>{self.username.trim().toLowerCase()};
    for (final m in memberUsernames) {
      final norm = m.trim().toLowerCase();
      if (norm.isNotEmpty) memberSet.add(norm);
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final group = MeshGroup(
      groupId: const Uuid().v4(),
      ownerUsername: self.username,
      groupName: cleanName,
      creatorUsername: self.username,
      members: memberSet.toList(),
      lastMessagePreview: 'Group created (${memberSet.length} members)',
      lastActivityMs: now,
    );
    await db.upsertGroup(group);
    await _reloadGroups();
    unawaited(meshEngine.sendGroupCreate(group));
    await openGroupChat(group.groupId);
  }

  Future<void> addMembersToGroup(
    String groupId,
    List<String> newMembers,
  ) async {
    final self = _account;
    if (self == null) return;
    final existing = await db.getGroup(self.username, groupId);
    if (existing == null) return;

    final merged = <String>{
      ...existing.members.map((e) => e.trim().toLowerCase()),
      ...newMembers
          .map((e) => e.trim().toLowerCase())
          .where((e) => e.isNotEmpty),
    }.toList();

    final updated = existing.copyWith(
      members: merged,
      lastActivityMs: DateTime.now().millisecondsSinceEpoch,
    );
    await db.upsertGroup(updated);
    await _reloadGroups();
    unawaited(meshEngine.sendGroupCreate(updated));
  }

  Future<void> clearGroupChat(String groupId) async {
    final self = _account;
    if (self == null) return;
    final convKey = 'group:$groupId';
    await db.clearChatMessages(
      ownerUsername: self.username,
      peerUsername: convKey,
    );
    final existing = await db.getGroup(self.username, groupId);
    if (existing != null) {
      await db.upsertGroup(existing.copyWith(lastMessagePreview: ''));
    }
    if (_selectedGroupId == groupId) {
      await _reloadMessages(convKey);
    }
    await _reloadGroups();
  }

  Future<void> deleteGroupAndChat(String groupId) async {
    final self = _account;
    if (self == null) return;
    await db.deleteGroupAndChat(
      ownerUsername: self.username,
      groupId: groupId,
    );
    if (_selectedGroupId == groupId) {
      closeChat();
    }
    await _reloadGroups();
  }

  Future<void> updateSettings(UserMeshSettings updated) async {
    _settings = updated;
    notifyListeners();
    await db.setSetting('theme_option', updated.themeOption.name);
    await db.setSetting('mesh_enabled', updated.meshEnabled.toString());
    await db.setSetting(
      'mesh_extender_enabled',
      updated.meshExtenderEnabled.toString(),
    );
    await db.setSetting('hop_limit', updated.hopLimit.toString());
    await db.setSetting(
      'background_running_enabled',
      updated.backgroundRunningEnabled.toString(),
    );
    await db.setSetting(
      'windows_minimize_to_tray',
      updated.windowsMinimizeToTray.toString(),
    );

    unawaited(_syncMeshSafely());
  }

  Future<void> _loadSettings() async {
    final themeStr = await db.getSetting('theme_option');
    final meshStr = await db.getSetting('mesh_enabled');
    final extStr = await db.getSetting('mesh_extender_enabled');
    final hopStr = await db.getSetting('hop_limit');
    final bgStr = await db.getSetting('background_running_enabled');
    final trayStr = await db.getSetting('windows_minimize_to_tray');

    _settings = UserMeshSettings(
      themeOption: AppThemeOption.values.firstWhere(
        (e) => e.name == themeStr,
        orElse: () => AppThemeOption.system,
      ),
      meshEnabled: meshStr == null ? true : meshStr == 'true',
      meshExtenderEnabled: extStr == null ? true : extStr == 'true',
      hopLimit: int.tryParse(hopStr ?? '5') ?? 5,
      backgroundRunningEnabled: bgStr == null ? true : bgStr == 'true',
      windowsMinimizeToTray: trayStr == null ? true : trayStr == 'true',
    );
  }

  Future<void> _reloadPeers() async {
    if (_account == null) return;
    _peers = await db.getPeers(_account!.username);
    notifyListeners();
  }

  Future<void> _reloadGroups() async {
    if (_account == null) return;
    _groups = await db.getGroups(_account!.username);
    notifyListeners();
  }

  Future<void> _reloadMessages(String conversationKey) async {
    if (_account == null) return;
    _activeMessages = await db.getMessages(_account!.username, conversationKey);
    notifyListeners();
  }

  bool get isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
}
